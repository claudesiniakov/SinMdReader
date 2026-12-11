import SwiftUI
import WebKit

struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var updater: Updater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    /// Панель, закрытая перетаскиванием края, становится «скрытой».
    private var panelShown: Binding<Bool> {
        Binding(get: { state.panel != .closed },
                set: { shown in
                    if !shown { state.panel = .closed } else if state.panel == .closed { state.panel = .open }
                })
    }

    private var modeSelection: Binding<EditorMode> {
        Binding(get: { state.mode }, set: { state.setMode($0) })
    }

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 190, ideal: 240, max: 360)
        } detail: {
            EditorPane()
        }
        .navigationTitle(state.title)
        .navigationSubtitle(state.subtitle)
        .inspector(isPresented: panelShown) {
            if state.panel == .compact {
                CompactInspector()
                    .inspectorColumnWidth(CompactInspector.width)
            } else {
                InspectorPane()
                    .inspectorColumnWidth(min: 220, ideal: 264, max: 380)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { state.openFolder() } label: { Image(systemName: "folder") }
                    .help("Открыть папку (⌘O)")
            }
            ToolbarItem(placement: .principal) {
                Picker("Режим", selection: modeSelection) {
                    ForEach(EditorMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 270)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { state.save() } label: { Image(systemName: "arrow.down.document") }
                    .help("Сохранить (⌘S)")
                    .disabled(!state.isDirty)
                Menu {
                    Picker("Тема", selection: $state.theme) {
                        ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: state.dark ? "sun.max" : "moon")
                } primaryAction: {
                    state.toggleTheme()
                }
                .help("Тема: \(state.theme.title.lowercased())")
                Menu {
                    Picker("Правая панель", selection: $state.panel) {
                        ForEach(PanelState.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: state.panel.symbol)
                } primaryAction: {
                    state.panel = state.panel.next
                }
                .help("Правая панель: \(state.panel.title.lowercased()) (⌘⌥I — следующее состояние)")
            }
        }
        .alert("SinMdReader", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) {
            Button("ОК") { state.message = nil }
        } message: {
            Text(state.message ?? "")
        }
        .sheet(isPresented: $updater.showSheet) { UpdateSheet(updater: updater) }
        .onAppear {
            state.reopenWindow = { openWindow(id: "main") }
            state.openSettingsAction = { openSettings() }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var state: AppState

    private var selection: Binding<URL?> {
        Binding(get: { state.selected }, set: { if let url = $0 { state.openIfFile(url) } })
    }

    var body: some View {
        List(selection: selection) {
            if state.projects.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Папка не открыта").foregroundStyle(.secondary)
                    Button("Открыть папку…") { state.openFolder() }
                }
                .padding(.vertical, 6)
            }
            ForEach(state.projects) { project in
                Section(project.name) {
                    OutlineGroup(project.root.children ?? [], children: \.children) { node in
                        Label {
                            Text(node.isDirectory ? node.name : node.id.deletingPathExtension().lastPathComponent)
                        } icon: {
                            Image(systemName: node.isDirectory ? "folder" : "text.document")
                        }
                        .tag(node.id)
                        .help(node.id.path)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct EditorPane: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var updater: Updater

    var body: some View {
        VStack(spacing: 0) {
            TabStrip()
            Divider()
            EditorWebView(editor: state.editor)
            Divider()
            HStack(spacing: 14) {
                Text("\(state.words) слов")
                Text("\(state.markdown.count) символов")
                Text("≈ \(max(1, state.words / 200)) мин чтения")
                Text(state.mode.title)
                Spacer()
                if state.isDirty { Label("не сохранено", systemImage: "circle.fill").labelStyle(.titleAndIcon) }
                Text(state.currentFile == nil ? "демо" : "UTF-8 · Markdown")
                if let badge = updater.badge {
                    Button { updater.showSheet = true } label: {
                        Label(badge, systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .help("Подробности и установка обновления")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 24)
        }
    }
}

struct EditorWebView: NSViewRepresentable {
    let editor: WebEditor

    func makeNSView(context: Context) -> WKWebView { editor.webView }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct Tool: Identifiable {
    let id: String
    let label: String
    let symbol: String?
    let help: String

    init(_ id: String, label: String = "", symbol: String? = nil, help: String) {
        self.id = id
        self.label = label
        self.symbol = symbol
        self.help = help
    }
}

let tools: [Tool] = [
    Tool("h1", label: "H1", help: "Заголовок 1"),
    Tool("h2", label: "H2", help: "Заголовок 2"),
    Tool("h3", label: "H3", help: "Заголовок 3"),
    Tool("p", label: "¶", help: "Обычный текст"),
    Tool("bold", symbol: "bold", help: "Жирный"),
    Tool("italic", symbol: "italic", help: "Курсив"),
    Tool("strike", symbol: "strikethrough", help: "Зачёркнутый"),
    Tool("code", symbol: "chevron.left.forwardslash.chevron.right", help: "Код в строке"),
    Tool("link", symbol: "link", help: "Ссылка"),
    Tool("quote", symbol: "text.quote", help: "Цитата"),
    Tool("ul", symbol: "list.bullet", help: "Маркированный список"),
    Tool("ol", symbol: "list.number", help: "Нумерованный список"),
    Tool("task", symbol: "checklist", help: "Список задач"),
    Tool("codeblock", symbol: "curlybraces", help: "Блок кода"),
    Tool("table", symbol: "tablecells", help: "Таблица"),
    Tool("diagram", symbol: "point.3.connected.trianglepath.dotted", help: "Диаграмма Mermaid"),
    Tool("hr", symbol: "minus", help: "Разделитель"),
    Tool("undo", symbol: "arrow.uturn.backward", help: "Отменить"),
    Tool("redo", symbol: "arrow.uturn.forward", help: "Повторить"),
]

/// Кнопка инструмента: иконка или короткая подпись, подсветка активного форматирования.
struct ToolButton: View {
    @EnvironmentObject private var state: AppState
    let tool: Tool

    var body: some View {
        Button { state.run(tool.id) } label: {
            Group {
                if let symbol = tool.symbol {
                    Image(systemName: symbol)
                } else {
                    Text(tool.label)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 20)
        }
        .buttonStyle(.bordered)
        .tint(state.activeMarks.contains(tool.id) ? Color.accentColor : nil)
        .help(tool.help)
    }
}

struct TocList: View {
    @EnvironmentObject private var state: AppState
    var onPick: () -> Void = {}

    var body: some View {
        if state.toc.isEmpty {
            Text("В документе нет заголовков")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            List(state.toc) { item in
                Button {
                    state.goto(item)
                    onPick()
                } label: {
                    Text(item.text)
                        .lineLimit(1)
                        .padding(.leading, CGFloat(max(0, item.level - 1)) * 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .font(item.level <= 2 ? .callout : .caption)
            }
            .listStyle(.inset)
        }
    }
}

struct InspectorPane: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Инструменты")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                ForEach(tools) { ToolButton(tool: $0) }
            }
            .padding(10)
            .disabled(state.mode == .read)

            Divider()

            Text("Содержание")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
            TocList()

            Divider()
            SettingsButton()
                .padding(10)
        }
    }
}

/// Компактная панель: инструменты одной колонкой иконок, содержание — во всплывающем окне.
struct CompactInspector: View {
    static let width: CGFloat = 52

    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            toolColumn
            Divider()
            SettingsButton(compact: true)
                .padding(8)
        }
    }

    private var toolColumn: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                Button { state.showTocPopover.toggle() } label: {
                    Image(systemName: "list.bullet.indent").frame(maxWidth: .infinity, minHeight: 20)
                }
                .buttonStyle(.bordered)
                .help("Содержание")
                .popover(isPresented: $state.showTocPopover, arrowEdge: .leading) {
                    TocList { state.showTocPopover = false }
                        .environmentObject(state)
                        .frame(width: 260, height: 340)
                }
                Divider().padding(.vertical, 4)
                ForEach(tools) { ToolButton(tool: $0) }
                    .disabled(state.mode == .read)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
    }
}

/// Полоса вкладок над документом: плоские прямоугольные вкладки во всю ширину,
/// активная — цветом документа и с тонкой акцентной рамкой, точка — несохранённые правки.
struct TabStrip: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(state.tabs) { tab in
                    TabChip(tab: tab, active: tab.id == state.activeTabID)
                }
            }
        }
        // Иначе ScrollView в VStack тянется по высоте и растягивает вкладки на всё окно.
        .fixedSize(horizontal: false, vertical: true)
        // Непрозрачный цвет, а не материал: в снимках изнутри приложения материалы рисуются чёрным.
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

struct TabChip: View {
    @EnvironmentObject private var state: AppState
    let tab: DocumentTab
    let active: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(tab.title)
                .lineLimit(1)
                .foregroundStyle(active ? .primary : .secondary)
            if tab.isDirty {
                Circle()
                    .fill(.orange)
                    .frame(width: 6, height: 6)
                    .help("Есть несохранённые изменения")
            }
            Button { state.closeTab(tab.id) } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Закрыть вкладку (⌘W)")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxHeight: .infinity)
        .background(active ? Color(nsColor: .textBackgroundColor) : .clear)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 0.5)
        }
        .overlay {
            if active {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { state.activate(tab.id) }
        .contextMenu {
            Button("Закрыть") { state.closeTab(tab.id) }
            Button("Закрыть остальные") { state.closeOtherTabs(tab.id) }
        }
        .help(tab.file?.path ?? "демо-документ")
    }
}
