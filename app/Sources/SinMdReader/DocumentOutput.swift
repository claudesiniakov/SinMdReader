import AppKit
import WebKit

enum DocumentOutputAction {
    case print, pdf

    var shortcutAction: ShortcutAction {
        switch self {
        case .print: return .print
        case .pdf: return .exportPDF
        }
    }

    var errorTitle: String {
        switch self {
        case .print: return "Не удалось напечатать документ"
        case .pdf: return "Не удалось экспортировать PDF"
        }
    }
}

enum DocumentOutputError: LocalizedError {
    case editorNotReady, missingDocument, pageNotReady, exportFailed

    var errorDescription: String? {
        switch self {
        case .editorNotReady: return "Редактор ещё загружается."
        case .missingDocument: return "Редактор не вернул содержимое документа."
        case .pageNotReady: return "Не удалось загрузить страницу для печати."
        case .exportFailed: return "Система печати не создала файл PDF."
        }
    }
}

/// A separate WebKit view keeps the editor in its current mode while AppKit paginates the reading view.
@MainActor
final class DocumentOutput: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private let renderWindow: NSWindow
    private let sourceURL = URL(string: "sinmd://app/index.html")!
    private var pageLoaded: CheckedContinuation<Void, Error>?
    private var loadTimeout: Task<Void, Never>?
    private var operationFinished: CheckedContinuation<Bool, Never>?

    init(resourceRoot: URL) {
        let frame = CGRect(x: 0, y: 0, width: 720, height: 900)
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(AppSchemeHandler(root: resourceRoot), forURLScheme: "sinmd")
        webView = WKWebView(frame: frame, configuration: configuration)
        renderWindow = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        renderWindow.contentView = webView
        webView.navigationDelegate = self
    }

    func load(_ html: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            pageLoaded = continuation
            loadTimeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(30)) }
                catch { return }
                guard let self else { return }
                finishLoading(.failure(DocumentOutputError.pageNotReady))
                webView.stopLoading()
            }
            if webView.loadHTMLString(html, baseURL: sourceURL) == nil {
                finishLoading(.failure(DocumentOutputError.pageNotReady))
            }
        }
    }

    func printDocument(title: String, from window: NSWindow) async {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.jobDisposition = .spool
        let operation = makeOperation(title: title, info: info)
        _ = await run(operation, from: window)
    }

    func exportPDF(title: String, to destination: URL, from window: NSWindow) async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let stagedFile = temp.appendingPathComponent("document.pdf")

        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.jobDisposition = .save
        info.isVerticallyCentered = false
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] = stagedFile
        info.isSelectionOnly = false
        info.dictionary().removeObject(forKey: NSPrintInfo.AttributeKey.firstPage.rawValue)
        info.dictionary().removeObject(forKey: NSPrintInfo.AttributeKey.lastPage.rawValue)
        let operation = makeOperation(title: title, info: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false

        guard await run(operation, from: window),
              let data = try? Data(contentsOf: stagedFile, options: .mappedIfSafe),
              data.starts(with: Data("%PDF-".utf8)) else {
            throw DocumentOutputError.exportFailed
        }
        try data.write(to: destination, options: .atomic)
    }

    private func makeOperation(title: String, info: NSPrintInfo) -> NSPrintOperation {
        let operation = webView.printOperation(with: info)
        operation.jobTitle = title
        operation.canSpawnSeparateThread = false
        operation.view?.frame = webView.bounds
        return operation
    }

    private func run(_ operation: NSPrintOperation, from window: NSWindow) async -> Bool {
        await withCheckedContinuation { continuation in
            operationFinished = continuation
            operation.runModal(for: window, delegate: self,
                               didRun: #selector(printDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
    }

    @objc private func printDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let continuation = operationFinished
        operationFinished = nil
        continuation?.resume(returning: success)
    }

    private func finishLoading(_ result: Result<Void, Error>) {
        let continuation = pageLoaded
        pageLoaded = nil
        loadTimeout?.cancel()
        loadTimeout = nil
        continuation?.resume(with: result)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        let isOutputPage = url == sourceURL || url?.scheme == "about" || url == nil
        decisionHandler(action.navigationType == .other && isOutputPage ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading(.success(Void()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoading(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishLoading(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading(.failure(DocumentOutputError.pageNotReady))
    }
}
