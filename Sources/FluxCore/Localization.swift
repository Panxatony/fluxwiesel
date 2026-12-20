import Foundation

/// The languages the software speaks.
public enum Language: String, Sendable, CaseIterable, Identifiable {
    case german = "de"
    case english = "en"

    public var id: String { rawValue }

    /// The language's own name for itself.
    public var displayName: String {
        switch self {
        case .german: "Deutsch"
        case .english: "English"
        }
    }

    /// German for German-speaking systems, English for everyone else.
    public static var system: Language {
        let preferred = Locale.preferredLanguages.first ?? ProcessInfo.processInfo.environment["LANG"] ?? ""
        return preferred.lowercased().hasPrefix("de") ? .german : .english
    }
}

/// A piece of user-visible text. The source is written in German; every
/// interpolated value becomes a placeholder, so that the text can be looked
/// up as a whole and the values put back in, possibly in another order.
///
/// Write `L("Spur \(cylinder) gelesen")`; the English table holds
/// `"Spur %@ gelesen": "Track %@ read"`.
public struct LText: ExpressibleByStringInterpolation, Sendable {
    public var key: String
    public var arguments: [String]

    public init(stringLiteral value: String) {
        // A literal per cent sign must survive the placeholder substitution.
        key = value
        arguments = []
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        arguments = stringInterpolation.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) { key += literal }

        public mutating func appendInterpolation<T>(_ value: T) {
            key += "%@"
            arguments.append(String(describing: value))
        }

        public mutating func appendInterpolation(_ value: Double, specifier: String) {
            key += "%@"
            arguments.append(String(format: specifier, value))
        }
    }

    public static func + (a: LText, b: LText) -> LText {
        var joined = a
        joined.key += b.key
        joined.arguments += b.arguments
        return joined
    }
}

public enum L10n {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current = Language.system

    /// The language all text is produced in. Text that already exists (log
    /// lines, error messages) keeps the language it was made in.
    public static var language: Language {
        get { scoped ?? lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    /// Overrides the language for the current task only; see `with`.
    @TaskLocal private static var scoped: Language?

    /// Runs `body` with all text in `language`, without touching the setting.
    public static func with<T>(_ language: Language, _ body: () throws -> T) rethrows -> T {
        try $scoped.withValue(language, operation: body)
    }

    /// Looks a German text up in the table of `language`; German and texts
    /// without a translation come back unchanged.
    public static func translate(_ german: String, to language: Language = L10n.language) -> String {
        language == .english ? english[german] ?? german : german
    }

    static func render(_ text: LText, in language: Language) -> String {
        let template = translate(text.key, to: language)
        guard !text.arguments.isEmpty else { return template }

        // Fill in "%@" in order, or "%1$@", "%2$@" … by position.
        var out = ""
        var next = 0
        var rest = Substring(template)
        while let percent = rest.firstIndex(of: "%") {
            out += rest[..<percent]
            let after = rest[rest.index(after: percent)...]
            if after.hasPrefix("@") {
                out += next < text.arguments.count ? text.arguments[next] : ""
                next += 1
                rest = after.dropFirst()
            } else if let digit = after.first?.wholeNumberValue, after.dropFirst().hasPrefix("$@") {
                out += (1...text.arguments.count).contains(digit) ? text.arguments[digit - 1] : ""
                rest = after.dropFirst(3)
            } else {
                out += "%"
                rest = after
            }
        }
        return out + rest
    }
}

/// The text in the current language.
public func L(_ text: LText) -> String {
    L10n.render(text, in: L10n.language)
}
