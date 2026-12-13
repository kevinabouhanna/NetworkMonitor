import Foundation

/// The widget's words, from the app's own tables (#108).
///
/// `bundle.sh` copies `Resources/Localization/<code>.lproj` into the extension
/// too, so the widget and the app read the same translations and `make test`
/// checks them the same way. The language is the app's: the app writes the one
/// it shows into the figures, so a language chosen in its Settings reaches the
/// widget. Before the app has written anything, the Mac's.
public final class WidgetText {
    public static let shared = WidgetText()

    /// The language the words are in, as its table's code (`en`, `zh-Hans`).
    public private(set) var code = "en"
    private var directory: URL?
    private var available: [String] = ["en"]
    private var table: [String: String] = [:]
    private let lock = NSLock()

    public init(directory: URL? = Bundle.main.resourceURL) {
        useTables(in: directory)
    }

    /// Reads the tables from `directory`. The tests point it at
    /// `Resources/Localization` in the checkout.
    public func useTables(in directory: URL?) {
        lock.lock()
        self.directory = directory
        let found = (try? FileManager.default.contentsOfDirectory(atPath: directory?.path ?? "")) ?? []
        available = ["en"] + found.filter { $0.hasSuffix(".lproj") && $0 != "Base.lproj" && $0 != "en.lproj" }
            .map { String($0.dropLast(".lproj".count)) }.sorted()
        lock.unlock()
        use(Self.match(Locale.preferredLanguages, available: available))
    }

    /// Shows the words in `code`, or in the Mac's language when the app hasn't
    /// said which.
    public func use(_ code: String?) {
        lock.lock()
        let chosen = code.map { Self.match([$0], available: available) }
            ?? Self.match(Locale.preferredLanguages, available: available)
        if chosen != self.code || table.isEmpty {
            self.code = chosen
            table = chosen == "en" ? [:] : Self.read(directory?.appendingPathComponent("\(chosen).lproj/Localizable.strings"))
        }
        lock.unlock()
    }

    /// The text for `english`, with its `%@` filled in from `arguments`.
    public func text(_ english: String, _ arguments: [String] = []) -> String {
        lock.lock()
        let translated = table[english]
        lock.unlock()
        let text = translated.flatMap { $0.isEmpty ? nil : $0 } ?? english
        return arguments.isEmpty ? text : Self.fill(text, arguments)
    }

    /// For dates and numbers: the language shown, with the Mac's region and
    /// clock.
    public var locale: Locale {
        if Locale.current.language.languageCode == Locale(identifier: code).language.languageCode { return .current }
        let region = Locale.current.region?.identifier
        return Locale(identifier: region.map { "\(code)_\($0)" } ?? code)
    }

    /// The first of `preferred` with a table, English otherwise: the app's
    /// own rule, so the two pick the same.
    public static func match(_ preferred: [String], available: [String]) -> String {
        Bundle.preferredLocalizations(from: available, forPreferences: preferred).first ?? "en"
    }

    /// Replaces `%@`, `%n$@` and `%%`, as the app's own words do.
    public static func fill(_ text: String, _ arguments: [String]) -> String {
        var result = ""
        var next = 0
        var rest = Substring(text)
        while let percent = rest.firstIndex(of: "%") {
            result += rest[..<percent]
            let after = rest[rest.index(after: percent)...]
            if after.hasPrefix("%") {
                result += "%"
                rest = after.dropFirst()
            } else if after.hasPrefix("@") {
                result += next < arguments.count ? arguments[next] : ""
                next += 1
                rest = after.dropFirst()
            } else if let dollar = after.firstIndex(of: "$"),
                      let position = Int(after[..<dollar]),
                      after[after.index(after: dollar)...].hasPrefix("@") {
                result += position >= 1 && position <= arguments.count ? arguments[position - 1] : ""
                rest = after[after.index(dollar, offsetBy: 2)...]
            } else {
                result += "%"
                rest = after
            }
        }
        return result + rest
    }

    private static func read(_ url: URL?) -> [String: String] {
        guard let url, let table = NSDictionary(contentsOf: url) as? [String: String] else { return [:] }
        return table
    }
}

/// The widget's text in the language shown. Only a plain literal, which is the
/// key in every table, as in the app.
func L(_ english: String) -> String {
    WidgetText.shared.text(english)
}

/// `english` with its placeholders filled in, in order, from `arguments`.
func L(_ english: String, _ arguments: String...) -> String {
    WidgetText.shared.text(english, arguments)
}
