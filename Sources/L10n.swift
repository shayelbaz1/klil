import Foundation

/// Texts live in Resources/<lang>.lproj/Localizable.strings. {0}, {1} are replaced by the arguments.
enum Lang {
    static let supported = ["he", "en"]
    static var resources = ProcessInfo.processInfo.environment["KLIL_RESOURCES"] ?? Bundle.main.resourcePath ?? "."
    private(set) static var code = "en"
    private static var table: [String: String] = [:]
    static var isHebrew: Bool { code == "he" }

    static func use(_ choice: String) {     // "auto", "he" or "en"
        code = supported.contains(choice) ? choice
            : Locale.preferredLanguages.first.map { $0.hasPrefix("he") || $0.hasPrefix("iw") } == true ? "he" : "en"
        table = load(code)
    }
    static func load(_ c: String) -> [String: String] {
        NSDictionary(contentsOfFile: "\(resources)/\(c).lproj/Localizable.strings") as? [String: String] ?? [:]
    }
    static func text(_ key: String, _ args: [String]) -> String {
        args.enumerated().reduce(table[key] ?? key) { $0.replacingOccurrences(of: "{\($1.offset)}", with: $1.element) }
    }
}
func T(_ key: String, _ args: String...) -> String { Lang.text(key, args) }
