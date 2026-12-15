import SwiftUI
import WebKit

enum DiagramSyntax: String, CaseIterable, Identifiable {
    case mermaid, plantuml, dot, d2, dbml, structurizr, wardley

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mermaid: return "Mermaid"
        case .plantuml: return "PlantUML"
        case .dot: return "Graphviz DOT"
        case .d2: return "D2"
        case .dbml: return "DBML"
        case .structurizr: return "Structurizr DSL"
        case .wardley: return L10n.text("Карта Уордли")
        }
    }

    var starterCode: String {
        switch self {
        case .mermaid:
            return """
            flowchart LR
              A[\(L10n.text("Начало"))] --> B[\(L10n.text("Конец"))]
            """
        case .plantuml:
            return """
            @startuml
            actor "\(L10n.text("Пользователь"))" as User
            participant API
            User -> API : \(L10n.text("Запрос"))
            API --> User : \(L10n.text("Ответ"))
            @enduml
            """
        case .dot:
            return """
            digraph {
              rankdir=LR;
              start [label="\(L10n.text("Начало"))"];
              end [label="\(L10n.text("Конец"))"];
              start -> end;
            }
            """
        case .d2:
            return """
            direction: right
            start: \(L10n.text("Начало"))
            end: \(L10n.text("Конец"))
            start -> end
            """
        case .dbml:
            return """
            Table users {
              id integer [pk]
              name varchar
            }

            Table orders {
              id integer [pk]
              user_id integer
            }

            Ref: orders.user_id > users.id
            """
        case .structurizr:
            return """
            workspace {
              model {
                user = person "\(L10n.text("Пользователь"))"
                app = softwareSystem "\(L10n.text("Приложение"))"
                user -> app "\(L10n.text("Работает с документом"))"
              }
              views {
                systemContext app {
                  include *
                  autolayout lr
                }
              }
            }
            """
        case .wardley:
            let user = L10n.text("Пользователь")
            let editor = L10n.language == .english ? "Editor" : "Редактор"
            let storage = L10n.text("Хранилище")
            return """
            title \(L10n.text("Сервис документов"))
            anchor \(user) [0.95, 0.65]
            component \(editor) [0.72, 0.58]
            component \(storage) [0.38, 0.84]
            \(user)->\(editor)
            \(editor)->\(storage)
            """
        }
    }
}

struct DiagramDraft: Identifiable {
    let id = UUID()
    let syntax: DiagramSyntax
    let documentID: UUID
}

struct DiagramTypeChoices: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ForEach(DiagramSyntax.allCases) { syntax in
            Button(syntax.title) { state.startDiagram(syntax) }
        }
    }
}

struct DiagramComposer: View {
    @Environment(\.dismiss) private var dismiss
    let syntax: DiagramSyntax
    let dark: Bool
    let onInsert: (String) -> Void

    @State private var code: String
    @State private var preview: Result<String, Diagrams.DiagramError>?

    init(syntax: DiagramSyntax, dark: Bool, onInsert: @escaping (String) -> Void) {
        self.syntax = syntax
        self.dark = dark
        self.onInsert = onInsert
        _code = State(initialValue: syntax.starterCode)
    }

    private var codeIsEmpty: Bool { code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("Новая диаграмма · \(syntax.title)")).font(.headline)
            HSplitView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text("Код")).foregroundStyle(.secondary)
                    TextEditor(text: $code)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .accessibilityLabel(L10n.text("Код диаграммы"))
                }
                .padding(.trailing, 10)
                .frame(minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text("Предпросмотр")).foregroundStyle(.secondary)
                    previewPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.leading, 10)
                .frame(minWidth: 250, maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack {
                Spacer()
                Button(L10n.text("Отмена")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.text("Вставить диаграмму")) {
                    dismiss()
                    onInsert(code)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(codeIsEmpty)
            }
        }
        .padding(16)
        .frame(minWidth: 700, idealWidth: 820, minHeight: 420, idealHeight: 530)
        .task(id: code) { @MainActor in
            if codeIsEmpty {
                preview = nil
                return
            }
            let source = code
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
            guard !Task.isCancelled else { return }
            preview = Diagrams.shared.svg(for: source, syntax: syntax.rawValue)
        }
    }

    @ViewBuilder private var previewPane: some View {
        if codeIsEmpty {
            Text(L10n.text("Введите код диаграммы")).foregroundStyle(.secondary)
        } else {
            switch preview {
            case .some(.success(let svg)):
                DiagramSVGPreview(svg: svg, dark: dark)
            case .some(.failure(let error)):
                ScrollView {
                    Text(error.message)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case nil:
                ProgressView().controlSize(.small).accessibilityLabel(L10n.text("Предпросмотр диаграммы"))
            }
        }
    }
}

private struct DiagramSVGPreview: NSViewRepresentable {
    let svg: String
    let dark: Bool

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastHTML: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            decisionHandler(action.navigationType == .other && (url == nil || url?.scheme == "about") ? .allow : .cancel)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let colors = dark ? """
        :root { color-scheme: dark; --dg-node-fill: #2b303a; --dg-node-stroke: #5d6775;
          --dg-node-text: #e6e8eb; --dg-text: #e6e8eb; --dg-text-muted: #a7aeb8;
          --dg-line: #8b949e; --dg-edge-label-fill: #1e2026; }
        """ : ":root { color-scheme: light; }"
        let html = """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <style>
        \(colors)
        body { margin: 0; padding: 12px; background: Canvas; }
        svg { display: block; margin: auto; max-width: 100%; height: auto; }
        </style>
        \(svg)
        """
        guard context.coordinator.lastHTML != html else { return }
        context.coordinator.lastHTML = html
        view.loadHTMLString(html, baseURL: nil)
    }
}
