import Foundation

enum ReadingLink {
    case external(URL)
    case fragment(String)
    case document(URL, fragment: String?)

    static func resolve(_ href: String, from document: URL?) throws -> Self {
        let value = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return .fragment("") }
        if value.hasPrefix("#") {
            let raw = String(value.dropFirst())
            return .fragment(raw.removingPercentEncoding ?? raw)
        }

        let address = value.hasPrefix("//") ? "https:" + value : value
        let url: URL
        if let absolute = URL(string: address), absolute.scheme != nil {
            url = absolute
        } else {
            let base = value.hasPrefix("/") ? URL(fileURLWithPath: "/", isDirectory: true) : document
            guard let base else { throw LinkError.missingBase }
            guard let relative = URL(string: address, relativeTo: base) else { throw LinkError.invalidAddress }
            url = relative.absoluteURL
        }

        if let external = externalURL(url) { return .external(external) }
        let host = url.host?.lowercased() ?? ""
        guard url.isFileURL, host.isEmpty || host == "localhost",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw LinkError.unsupportedAddress
        }
        let fragment = parts.fragment
        parts.fragment = nil
        parts.query = nil
        guard let file = parts.url?.standardizedFileURL else { throw LinkError.invalidAddress }
        if Files.isMarkdown(file) { return .document(file, fragment: fragment) }
        if file.pathExtension.isEmpty && !file.hasDirectoryPath {
            let markdown = file.appendingPathExtension("md")
            if FileManager.default.fileExists(atPath: markdown.path) { return .document(markdown, fragment: fragment) }
        }
        throw LinkError.unsupportedDocument
    }

    static func externalURL(_ url: URL) -> URL? {
        switch url.scheme?.lowercased() {
        case "http", "https": return url.host?.isEmpty == false ? url : nil
        case "mailto": return url
        default: return nil
        }
    }

    static func previewAddress(_ href: String, from document: URL?) -> String {
        switch try? resolve(href, from: document) {
        case .external(let url):
            return url.absoluteString
        case .document(let url, let fragment):
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.fragment = fragment
            return parts?.string ?? url.absoluteString
        case .fragment, nil:
            return href
        }
    }

    private enum LinkError: LocalizedError {
        case missingBase, invalidAddress, unsupportedAddress, unsupportedDocument

        var errorDescription: String? {
            switch self {
            case .missingBase: return L10n.text("Сохраните документ, чтобы перейти по относительной ссылке.")
            case .invalidAddress: return L10n.text("Не удалось прочитать адрес ссылки.")
            case .unsupportedAddress: return L10n.text("Этот адрес не поддерживается.")
            case .unsupportedDocument: return L10n.text("Ссылка не ведёт на поддерживаемый Markdown-файл.")
            }
        }
    }
}
