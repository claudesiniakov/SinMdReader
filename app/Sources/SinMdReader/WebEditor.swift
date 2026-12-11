import Foundation
import WebKit

enum EditorMode: String, CaseIterable, Identifiable {
    case read, wysiwyg, source

    var id: String { rawValue }

    var title: String {
        switch self {
        case .read: return "Чтение"
        case .wysiwyg: return "Редактор"
        case .source: return "Markdown"
        }
    }
}

struct TocItem: Identifiable, Hashable {
    let id: Int
    let level: Int
    let text: String
}

/// What the app asks of the document view. The web editor answers it today; a
/// native editor can answer the same calls later without touching the app.
protocol DocumentEditor: AnyObject {
    func load(markdown: String, documentID: UUID)
    func setMode(_ mode: EditorMode)
    func run(command: String)
    func setLink(_ href: String)
    func goto(heading index: Int)
    func insertDiagram(_ code: String, syntax: String, documentID: UUID)
    func setTheme(dark: Bool)
}

/// The editor page bundled with the app, served over its own URL scheme so ES
/// modules load (file:// would block them) and nothing is fetched from the network.
final class WebEditor: NSObject, DocumentEditor, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    let webView: WKWebView

    var onChange: ((UUID, String) -> Void)?
    var onToc: (([TocItem]) -> Void)?
    var onMarks: ((Set<String>) -> Void)?
    var onLink: ((URL) -> Void)?

    private var ready = false
    private var pending: [String] = []
    /// SINMD_LOG=1 reports the bridge's traffic, for checking a build.
    private let logging = ProcessInfo.processInfo.environment["SINMD_LOG"] == "1"

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(AppSchemeHandler(root: Res.web), forURLScheme: "sinmd")
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(self, name: "sinmd")
        configuration.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "diagrams")
        if #available(macOS 13.3, *) { webView.isInspectable = true }
        webView.allowsMagnification = true
        if let url = URL(string: "sinmd://app/index.html") {
            webView.load(URLRequest(url: url))
        }
    }

    private func call(_ script: String) {
        if ready {
            webView.evaluateJavaScript(script, completionHandler: nil)
        } else {
            pending.append(script)
        }
    }

    // MARK: DocumentEditor

    func load(markdown: String, documentID: UUID) {
        call("sinmd.load(\(jsString(markdown)), \(jsString(documentID.uuidString)))")
    }
    func setMode(_ mode: EditorMode) { call("sinmd.setMode(\(jsString(mode.rawValue)))") }
    func run(command: String) { call("sinmd.command(\(jsString(command)))") }
    func setLink(_ href: String) { call("sinmd.link(\(jsString(href)))") }
    func goto(heading index: Int) { call("sinmd.goto(\(index))") }
    func insertDiagram(_ code: String, syntax: String, documentID: UUID) {
        call("sinmd.insertDiagram(\(jsString(code)), \(jsString(syntax)), \(jsString(documentID.uuidString)))")
    }
    func setTheme(dark: Bool) {
        if logging { NSLog("bridge: theme %@", dark ? "dark" : "light") }
        call("sinmd.setTheme(\(jsString(dark ? "dark" : "light")))")
    }

    // MARK: Messages from the page

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if logging { NSLog("bridge: %@", type) }
        switch type {
        case "ready":
            ready = true
            let queued = pending
            pending.removeAll()
            for script in queued { webView.evaluateJavaScript(script, completionHandler: nil) }
        case "change":
            if let rawID = body["documentID"] as? String, let id = UUID(uuidString: rawID),
               let markdown = body["markdown"] as? String {
                onChange?(id, markdown)
            }
        case "toc":
            let raw = body["items"] as? [[String: Any]] ?? []
            let items = raw.enumerated().map { index, item in
                TocItem(id: index, level: (item["level"] as? Int) ?? 1, text: (item["text"] as? String) ?? "")
            }
            if logging { NSLog("bridge: toc %d: %@", items.count, items.map(\.text).joined(separator: " | ")) }
            onToc?(items)
        case "marks":
            onMarks?(Set((body["marks"] as? [String]) ?? []))
        case "open-link":
            if let href = body["href"] as? String, let url = URL(string: href) { onLink?(url) }
        default:
            break
        }
    }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard let body = message.body as? [String: Any], let code = body["code"] as? String else {
            replyHandler(["error": "пустая диаграмма"], nil)
            return
        }
        let syntax = body["syntax"] as? String
        let started = Date()
        switch Diagrams.shared.svg(for: code, syntax: syntax) {
        case .success(let svg):
            if logging {
                NSLog("diagram: %@ ok, %d bytes, %.0f ms", syntax ?? "auto", svg.utf8.count, Date().timeIntervalSince(started) * 1000)
            }
            replyHandler(["svg": svg], nil)
        case .failure(let error):
            if logging { NSLog("diagram: %@ failed: %@", syntax ?? "auto", error.message) }
            replyHandler(["error": error.message], nil)
        }
    }
}

/// Serves the bundled editor page: nothing leaves the app, so it works offline.
final class AppSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL

    init(root: URL) {
        self.root = root.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.path), let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": Self.mime(for: file.pathExtension), "Content-Length": String(data.count)]
        )!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private static func mime(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "map": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}
