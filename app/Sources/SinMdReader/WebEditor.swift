import Foundation
import WebKit

enum EditorMode: String, CaseIterable, Identifiable {
    case read, wysiwyg, source

    var id: String { rawValue }

    var title: String {
        switch self {
        case .read: return L10n.text("Чтение")
        case .wysiwyg: return L10n.text("Редактор")
        case .source: return "Markdown"
        }
    }
}

struct TocItem: Identifiable, Hashable {
    let id: Int
    let level: Int
    let text: String
}

struct DocumentFindResult {
    let position: Int
    let total: Int
}

/// What the app asks of the document view. The web editor answers it today; a
/// native editor can answer the same calls later without touching the app.
protocol DocumentEditor: AnyObject {
    func load(markdown: String, documentID: UUID, isNote: Bool, isPlainText: Bool, mode: EditorMode)
    func setMode(_ mode: EditorMode)
    func run(command: String)
    func setLink(_ href: String)
    func goto(heading index: Int)
    func goto(fragment: String, documentID: UUID)
    func insertDiagram(_ code: String, syntax: String, documentID: UUID)
    func setTheme(_ style: AppearanceStyle)
    func setDocumentFontSize(_ size: Int)
}

/// The editor page bundled with the app, served over its own URL scheme so ES
/// modules load (file:// would block them) and nothing is fetched from the network.
final class WebEditor: NSObject, DocumentEditor, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    let webView: WKWebView

    var onChange: ((UUID, String) -> Void)?
    var onToc: (([TocItem]) -> Void)?
    var onMarks: ((Set<String>) -> Void)?
    var onLink: ((String, UUID, Bool) -> Void)?
    var onLinkHover: ((String?, UUID, EditorMode) -> Void)?
    var onDocumentWidthChange: ((Int) -> Void)?
    var onMissingFragment: ((UUID, String) -> Void)?
    var onFindResult: ((UUID, String, DocumentFindResult) -> Void)?

    private var ready = false
    private var pending: [(WKWebView) -> Void] = []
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
        if let url = URL(string: "sinmd://app/index.html?lang=\(L10n.language.rawValue)") {
            webView.load(URLRequest(url: url))
        }
    }

    private func call(_ script: String) {
        whenReady { $0.evaluateJavaScript(script, completionHandler: nil) }
    }

    private func whenReady(_ operation: @escaping (WKWebView) -> Void) {
        if ready {
            operation(webView)
        } else {
            pending.append(operation)
        }
    }

    // MARK: DocumentEditor

    func load(markdown: String, documentID: UUID, isNote: Bool, isPlainText: Bool, mode: EditorMode) {
        if isPlainText {
            whenReady { view in
                view.callAsyncJavaScript(
                    "sinmd.load(text, documentID, false, true, mode)",
                    arguments: ["text": markdown, "documentID": documentID.uuidString, "mode": mode.rawValue],
                    in: nil, in: .page
                ) { _ in }
            }
        } else {
            call("sinmd.load(\(jsString(markdown)), \(jsString(documentID.uuidString)), \(isNote), false, \(jsString(mode.rawValue)))")
        }
    }

    func setNoteAutosave(_ enabled: Bool, documentID: UUID) {
        call("sinmd.setNoteAutosave(\(enabled), \(jsString(documentID.uuidString)))")
    }
    func setMode(_ mode: EditorMode) { call("sinmd.setMode(\(jsString(mode.rawValue)))") }
    func run(command: String) { call("sinmd.command(\(jsString(command)))") }
    func setLink(_ href: String) { call("sinmd.link(\(jsString(href)))") }
    func goto(heading index: Int) { call("sinmd.goto(\(index))") }
    func goto(fragment: String, documentID: UUID) {
        call("void sinmd.gotoFragment(\(jsString(fragment)), \(jsString(documentID.uuidString)))")
    }
    func insertDiagram(_ code: String, syntax: String, documentID: UUID) {
        call("sinmd.insertDiagram(\(jsString(code)), \(jsString(syntax)), \(jsString(documentID.uuidString)))")
    }
    func setTheme(_ style: AppearanceStyle) {
        if logging { NSLog("bridge: style %@", style.rawValue) }
        call("sinmd.setTheme(\(jsString(style.isDark ? "dark" : "light")), \(jsString(style.rawValue)))")
    }

    func setDocumentFontSize(_ size: Int) {
        call("sinmd.setDocumentFontSize(\(size))")
    }

    func setDocumentWidth(_ width: Int) {
        call("sinmd.setDocumentWidth(\(width))")
    }

    func setFindQuery(_ query: String, documentID: UUID) {
        call("sinmd.setFindQuery(\(jsString(query)), \(jsString(documentID.uuidString)))")
    }

    func moveFind(by offset: Int, documentID: UUID) {
        call("sinmd.moveFind(\(offset), \(jsString(documentID.uuidString)))")
    }

    func focusDocument() {
        webView.window?.makeFirstResponder(webView)
        call("sinmd.focusDocument()")
    }

    @MainActor
    func printableHTML(documentID: UUID, title: String) async throws -> String {
        guard ready else { throw DocumentOutputError.editorNotReady }
        return try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(
                "return await sinmd.printableHTML(documentID, title)",
                arguments: ["documentID": documentID.uuidString, "title": title],
                in: nil, in: .page,
                completionHandler: { result in
                    continuation.resume(with: result.flatMap { value in
                        guard let html = value as? String, !html.isEmpty else {
                            return .failure(DocumentOutputError.missingDocument)
                        }
                        return .success(html)
                    })
                }
            )
        }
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
            for operation in queued { operation(webView) }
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
        case "find-results":
            if let rawID = body["documentID"] as? String, let id = UUID(uuidString: rawID),
               let query = body["query"] as? String, let position = body["position"] as? Int,
               let total = body["total"] as? Int {
                onFindResult?(id, query, DocumentFindResult(position: position, total: total))
            }
        case "open-link":
            if let href = body["href"] as? String, let rawID = body["documentID"] as? String,
               let id = UUID(uuidString: rawID), let inReading = body["inReading"] as? Bool {
                onLink?(href, id, inReading)
            }
        case "link-hover":
            if let rawID = body["documentID"] as? String, let id = UUID(uuidString: rawID),
               let rawMode = body["mode"] as? String, let mode = EditorMode(rawValue: rawMode) {
                onLinkHover?(body["href"] as? String, id, mode)
            }
        case "document-width":
            if let width = body["width"] as? Int { onDocumentWidthChange?(width) }
        case "missing-fragment":
            if let fragment = body["fragment"] as? String, let rawID = body["documentID"] as? String,
               let id = UUID(uuidString: rawID) {
                onMissingFragment?(id, fragment)
            }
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
            replyHandler(["error": L10n.text("пустая диаграмма")], nil)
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
