import Foundation

/// Where a click on the widget takes you in the app (#108), as a
/// `networkmonitor:` link the app opens.
///
/// Only these, and only to show a window: a link from anywhere else (a web
/// page can offer one too) can do no more than the widget can.
public enum WidgetLink: Equatable {
    /// Usage History on today, or narrowed to one of today's apps.
    case today(app: String?)
    /// Usage History on one day.
    case day(Date)
    /// Ads and Trackers.
    case ads

    public static let scheme = "networkmonitor"

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        switch self {
        case .today(let app):
            parts.host = "usage-history"
            if let app { parts.queryItems = [URLQueryItem(name: "app", value: app)] }
        case .day(let start):
            parts.host = "usage-history"
            parts.queryItems = [URLQueryItem(name: "day", value: String(Int64(start.timeIntervalSince1970)))]
        case .ads:
            parts.host = "ads"
        }
        return parts.url ?? URL(string: "\(Self.scheme)://usage-history")!
    }

    /// The link's place in the app, or nil for anything else.
    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let query = Dictionary((parts.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
                               uniquingKeysWith: { first, _ in first })
        switch parts.host?.lowercased() {
        case "usage-history":
            if let day = query["day"] {
                guard let seconds = Int64(day), seconds > 0 else { return nil }
                self = .day(Date(timeIntervalSince1970: TimeInterval(seconds)))
            } else if let app = query["app"] {
                guard !app.isEmpty, app.count <= 1024 else { return nil }
                self = .today(app: app)
            } else {
                self = .today(app: nil)
            }
        case "ads":
            self = .ads
        default:
            return nil
        }
    }
}
