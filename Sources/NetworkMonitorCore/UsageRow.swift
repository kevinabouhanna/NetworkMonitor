import Foundation

/// One row in the popover list.
public struct UsageRow: Identifiable, Equatable {
    public let id: String
    public let displayName: String
    public let bytesIn: Int64
    public let bytesOut: Int64
    public let bundlePath: String?
    public let isSystem: Bool
    /// Moved bytes within the last couple of seconds. True for a parent when
    /// either it or any of its children is active — the dot answers "is this app
    /// on the network", and a process it launched counts.
    public let isActive: Bool
    /// Processes this app launched that live outside its bundle, biggest first.
    /// Empty for all but a handful of rows.
    public let children: [UsageRow]
    /// This process's own bytes by the kind of network they used, for History's
    /// bars (#70). Empty in the popover, which is one network at a time.
    public let ownKinds: [NetworkFingerprint.Kind: Int64]
    /// What of `ownKinds` went up, for the bars of one direction (#955).
    public let ownKindsOut: [NetworkFingerprint.Kind: Int64]

    /// Bytes billed to this process alone.
    public var ownTotal: Int64 { bytesIn + bytesOut }

    /// What the row displays: this app and everything it started.
    ///
    /// Combined rather than own-only so the visible rows still sum to the
    /// headline. A child's bytes have to be counted exactly once, and counting
    /// them in the parent is what lets the breakdown stay hidden by default.
    public var total: Int64 { ownTotal + children.reduce(0) { $0 + $1.total } }

    /// What of `total` went up, this app's and its parts' (#883).
    public var totalOut: Int64 { bytesOut + children.reduce(0) { $0 + $1.totalOut } }

    public var hasChildren: Bool { !children.isEmpty }

    /// `ownKinds` with every child's, the split of `total`.
    public var kinds: [NetworkFingerprint.Kind: Int64] {
        children.reduce(into: ownKinds) { sum, child in
            sum.merge(child.kinds, uniquingKeysWith: +)
        }
    }

    /// What of `kinds` went up.
    public var kindsOut: [NetworkFingerprint.Kind: Int64] {
        children.reduce(into: ownKindsOut) { sum, child in
            sum.merge(child.kindsOut, uniquingKeysWith: +)
        }
    }

    /// The split of what `direction` shows.
    public func kinds(_ direction: DataDirection) -> [NetworkFingerprint.Kind: Int64] {
        switch direction {
        case .both: return kinds
        case .up:   return kindsOut
        case .down: return kinds.merging(kindsOut, uniquingKeysWith: -)
        }
    }

    public init(id: String, displayName: String, bytesIn: Int64, bytesOut: Int64,
                bundlePath: String?, isSystem: Bool, isActive: Bool,
                children: [UsageRow] = [], ownKinds: [NetworkFingerprint.Kind: Int64] = [:],
                ownKindsOut: [NetworkFingerprint.Kind: Int64] = [:]) {
        self.id = id
        self.displayName = displayName
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.bundlePath = bundlePath
        self.isSystem = isSystem
        self.isActive = isActive
        self.children = children
        self.ownKinds = ownKinds
        self.ownKindsOut = ownKindsOut
    }
}

extension UsageRow {

    /// Default window in which an app must have moved bytes to count as active.
    ///
    /// Matches `PowerProfile.performance`. On battery the caller passes a longer
    /// one, because the dot must not blink off between samples that are further
    /// apart — see `PowerProfile.activityWindow`.
    public static let activityWindow: TimeInterval = 2.0

    /// How many child rows an app shows before the tail is rolled up.
    ///
    /// The breakdown answers "which part of this app is using the network", and
    /// that is answered by the few processes actually moving bytes. A build tool
    /// launching a dozen short-lived helpers would otherwise turn one row into a
    /// wall of them, which is the thing the System group already exists to
    /// prevent. The remainder is summed into a single "Other" row rather than
    /// dropped, so the children still add up to the parent.
    public static let maxChildrenShown = 4

    /// Biggest first; ties broken by name so the order never depends on
    /// dictionary iteration, which is not stable between runs.
    public static func precedes(_ a: UsageRow, _ b: UsageRow) -> Bool {
        a.total != b.total ? a.total > b.total : a.displayName < b.displayName
    }

    /// Sorts children biggest first and folds everything past the cap into one
    /// "Other" row, so a breakdown stays a summary rather than a process list.
    ///
    /// The tail is summed, never discarded: the children have to keep adding up
    /// to the parent's total, which is what makes the whole list reconcile with
    /// the headline.
    static func rollUp(_ children: [UsageRow], parentKey: String) -> [UsageRow] {
        let sorted = children.sorted(by: precedes)
        guard sorted.count > maxChildrenShown else { return sorted }

        let shown = sorted.prefix(maxChildrenShown - 1)
        let rest = sorted.dropFirst(maxChildrenShown - 1)
        let other = UsageRow(
            id: "\(parentKey)\u{1}\u{1}other",
            displayName: L("Other (%@)", String(rest.count)),
            bytesIn: rest.reduce(0) { $0 + $1.bytesIn },
            bytesOut: rest.reduce(0) { $0 + $1.bytesOut },
            bundlePath: nil,
            isSystem: false,
            isActive: rest.contains(where: \.isActive),
            ownKinds: rest.reduce(into: [:]) { $0.merge($1.kinds, uniquingKeysWith: +) },
            ownKindsOut: rest.reduce(into: [:]) { $0.merge($1.kindsOut, uniquingKeysWith: +) })
        return Array(shown) + [other]
    }

    /// Splits a bucket's per-app totals into the two lists the popover shows,
    /// nesting adopted processes under the app that launched them.
    ///
    /// System rows are collapsed behind one expandable summary, so they are
    /// counted separately rather than competing with real apps for space.
    ///
    /// A parent named by a child but holding no traffic of its own still gets a
    /// row, synthesised from the child's `ParentApp`. Otherwise a terminal whose
    /// only network activity is the dev server it started would leave that
    /// server with nowhere to nest.
    ///
    /// `kinds` splits each app's own bytes by network kind, for History.
    public static func partition(
        apps: [String: AppTotals],
        lastActivity: [String: Date],
        now: Date,
        activityWindow: TimeInterval = UsageRow.activityWindow,
        kinds: [String: [NetworkFingerprint.Kind: Int64]] = [:],
        kindsOut: [String: [NetworkFingerprint.Kind: Int64]] = [:]
    ) -> (apps: [UsageRow], system: [UsageRow], systemTotal: Int64) {

        func isActive(_ key: String) -> Bool {
            lastActivity[key].map { now.timeIntervalSince($0) < activityWindow } ?? false
        }
        func leaf(_ key: String, _ totals: AppTotals) -> UsageRow {
            UsageRow(id: key,
                     displayName: totals.displayName,
                     bytesIn: totals.bytesIn,
                     bytesOut: totals.bytesOut,
                     bundlePath: totals.bundlePath,
                     isSystem: totals.isSystem,
                     isActive: isActive(key),
                     ownKinds: kinds[key] ?? [:],
                     ownKindsOut: kindsOut[key] ?? [:])
        }

        var topLevel: [String: UsageRow] = [:]
        var systemRows: [UsageRow] = []
        var systemTotal: Int64 = 0
        var childrenByParent: [String: [UsageRow]] = [:]
        var parentsByKey: [String: ParentApp] = [:]

        for (key, totals) in apps {
            if totals.isSystem {
                let row = leaf(key, totals)
                systemRows.append(row)
                systemTotal += row.total
            } else if let parent = totals.parent {
                childrenByParent[parent.key, default: []].append(leaf(key, totals))
                parentsByKey[parent.key] = parent
            } else {
                topLevel[key] = leaf(key, totals)
            }
        }

        var appRows: [UsageRow] = []
        for (key, row) in topLevel where childrenByParent[key] == nil {
            appRows.append(row)
        }
        for (parentKey, children) in childrenByParent {
            let sortedChildren = rollUp(children, parentKey: parentKey)
            if let existing = topLevel[parentKey] {
                appRows.append(UsageRow(id: existing.id,
                                        displayName: existing.displayName,
                                        bytesIn: existing.bytesIn,
                                        bytesOut: existing.bytesOut,
                                        bundlePath: existing.bundlePath,
                                        isSystem: false,
                                        isActive: existing.isActive
                                            || sortedChildren.contains(where: \.isActive),
                                        children: sortedChildren,
                                        ownKinds: existing.ownKinds,
                                        ownKindsOut: existing.ownKindsOut))
            } else if let parent = parentsByKey[parentKey] {
                appRows.append(UsageRow(id: parent.key,
                                        displayName: parent.displayName,
                                        bytesIn: 0, bytesOut: 0,
                                        bundlePath: parent.bundlePath,
                                        isSystem: false,
                                        isActive: sortedChildren.contains(where: \.isActive),
                                        children: sortedChildren))
            }
        }

        return (appRows.sorted(by: precedes), systemRows.sorted(by: precedes), systemTotal)
    }
}
