import Foundation

/// The languages of NetMet. German is the one in the code, and the key in English.txt.
public enum Language: CaseIterable {
    case german, english

    /// The one in use. Everything that shows texts asks for them again each time, so a change takes effect with the next drawing.
    /// Only the main thread changes it.
    public static var shown = Language.german

    /// The first of the languages that the user prefers decides, such as "de-AT". English is for everyone else.
    public static func preferred(_ languages: [String]) -> Language {
        let code = languages.first?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() }
        return code == "de" ? .german : .english
    }

    /// The lines of English.txt.
    static let entries: [(german: String, english: String)] = {
        let lines = String(decoding: PackageResources.English_txt, as: UTF8.self).split(whereSeparator: \.isNewline)
        return lines.filter { !$0.hasPrefix("#") }.compactMap { line in
            line.range(of: " = ").map { (german: String(line[..<$0.lowerBound]), english: String(line[$0.upperBound...])) }
        }
    }()

    static let table = Dictionary(entries.map { ($0.german, $0.english) }, uniquingKeysWith: { first, _ in first })
}

/// A text of NetMet in the language in use. Without a translation it stays German. Only for texts of NetMet, never for names from the Mac
/// or the user. Translating twice does no harm.
public func tr(_ german: String) -> String {
    switch Language.shown {
    case .german: german
    case .english: Language.table[german] ?? german
    }
}

/// The same with values in the places marked "{}", from left to right. What is in the values stays as it is.
public func tr(_ german: String, _ first: Any, _ others: Any...) -> String {
    var values = ([first] + others)[...]
    let parts = tr(german).components(separatedBy: "{}")
    return parts.dropFirst().reduce(parts[0]) { text, part in
        text + (values.popFirst().map { "\($0)" } ?? "{}") + part
    }
}
