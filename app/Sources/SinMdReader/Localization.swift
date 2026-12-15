import Foundation

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system
    case russian = "ru"
    case english = "en"

    static let defaultsKey = "interfaceLanguage"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: L10n.text("Как в системе")
        case .russian: "Русский"
        case .english: "English"
        }
    }
}

enum L10n {
    // Keep the entire interface in one language for the lifetime of the app.
    static let language: InterfaceLanguage = {
        if ProcessInfo.processInfo.environment["SINMD_SELFCHECK"] == "1" { return .russian }
        if let saved = UserDefaults.standard.string(forKey: InterfaceLanguage.defaultsKey),
           let language = InterfaceLanguage(rawValue: saved), language != .system {
            return language
        }
        let preferred = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return Locale(identifier: preferred).language.languageCode?.identifier == "ru" ? .russian : .english
    }()

    static let locale = Locale(identifier: language.rawValue)

    private static let english = Bundle(url: Res.dir.appendingPathComponent("en.lproj", isDirectory: true))
    private static let substitutions = try! NSRegularExpression(pattern: #"\{([0-9]+)\}"#)

    static func text(_ message: Message, language: InterfaceLanguage = L10n.language) -> String {
        let template = language == .english
            ? english?.localizedString(forKey: message.template, value: message.template, table: nil) ?? message.template
            : message.template
        guard !message.values.isEmpty else { return template }

        var result = template
        let range = NSRange(template.startIndex..., in: template)
        for match in substitutions.matches(in: template, range: range).reversed() {
            guard let indexRange = Range(match.range(at: 1), in: template),
                  let index = Int(template[indexRange]), message.values.indices.contains(index) else { continue }
            result = (result as NSString).replacingCharacters(in: match.range, with: message.values[index])
        }
        return result
    }

    static func count(_ number: Int, one: Message, few: Message, many: Message) -> String {
        if language == .english { return text(number == 1 ? one : many) }
        let lastTwo = number % 100
        if (11...14).contains(lastTwo) { return text(many) }
        switch number % 10 {
        case 1: return text(one)
        case 2...4: return text(few)
        default: return text(many)
        }
    }

    struct Message: ExpressibleByStringInterpolation {
        let template: String
        let values: [String]

        init(stringLiteral value: String) {
            template = value
            values = []
        }

        init(stringInterpolation: StringInterpolation) {
            template = stringInterpolation.template
            values = stringInterpolation.values
        }

        struct StringInterpolation: StringInterpolationProtocol {
            fileprivate var template = ""
            fileprivate var values: [String] = []

            init(literalCapacity: Int, interpolationCount: Int) {
                template.reserveCapacity(literalCapacity)
                values.reserveCapacity(interpolationCount)
            }

            mutating func appendLiteral(_ text: String) { template += text }

            mutating func appendInterpolation<Value>(_ value: Value) {
                template += "{\(values.count)}"
                values.append(String(describing: value))
            }
        }
    }
}
