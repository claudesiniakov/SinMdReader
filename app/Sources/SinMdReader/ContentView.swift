import AppKit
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
                Button { state.openFolder() } label: { Image(systemName: "folder.badge.plus") }
                    .help("Добавить папки (⌘O)")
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
                    .disabled(!state.canSave)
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
        .sheet(item: $state.diagramDraft) { draft in
            DiagramComposer(syntax: draft.syntax, dark: state.dark) { code in
                state.insertDiagram(code, draft: draft)
            }
        }
        .onAppear {
            state.reopenWindow = { openWindow(id: "main") }
            state.openSettingsAction = { openSettings() }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var state: AppState
    @State private var archiveExpanded = false

    private var selection: Binding<URL?> {
        Binding(get: { state.selected }, set: { if let url = $0 { state.openIfFile(url) } })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Папки").font(.headline)
                Spacer()
                Button { state.openFolder() } label: {
                    Label("Добавить папки…", systemImage: "plus").labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Добавить папки (⌘O)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            List(selection: selection) {
                if state.projects.isEmpty && state.archivedFolders.isEmpty {
                    Text("Добавьте папку с Markdown-файлами.").foregroundStyle(.secondary)
                }
                ForEach(state.projects) { project in
                    SidebarFolderRow(folder: project.root, isProject: true)
                }
                if !state.archivedFolders.isEmpty {
                    DisclosureGroup(isExpanded: $archiveExpanded) {
                        ForEach(state.archivedFolders, id: \.self) { folder in
                            HStack {
                                Label(folder.lastPathComponent, systemImage: "folder")
                                    .lineLimit(1)
                                Spacer()
                                Button { state.addFolders([folder], openFirst: false) } label: {
                                    Label("Вернуть из архива", systemImage: "arrow.uturn.backward")
                                        .labelStyle(.iconOnly)
                                }
                                .buttonStyle(.borderless)
                                .help("Вернуть из архива")
                            }
                            .help(folder.path)
                            .contextMenu {
                                Button("Вернуть из архива") { state.addFolders([folder], openFirst: false) }
                                Button("Переименовать…") { state.renameFolder(folder) }
                                Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                                Divider()
                                Button("Убрать из списка") { state.removeFolderFromSidebar(folder) }
                                Button("Переместить в Корзину…", role: .destructive) { state.trashFolder(folder) }
                            }
                        }
                    } label: {
                        Label("Архив", systemImage: "archivebox")
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }
}

private struct SidebarFolderRow: View {
    @EnvironmentObject private var state: AppState
    let folder: FileNode
    var isProject = false

    private var expanded: Binding<Bool> {
        Binding(get: { state.isFolderExpanded(folder.id, byDefault: isProject) },
                set: { state.setFolderExpanded(folder.id, $0) })
    }

    var body: some View {
        DisclosureGroup(isExpanded: expanded) {
            ForEach(folder.children ?? []) { node in
                if node.isDirectory {
                    SidebarFolderRow(folder: node)
                } else {
                    Label(node.id.deletingPathExtension().lastPathComponent, systemImage: "text.document")
                        .lineLimit(1)
                        .tag(node.id)
                        .help(node.id.path)
                }
            }
        } label: {
            Label(folder.name, systemImage: expanded.wrappedValue ? "folder.fill" : "folder")
                .lineLimit(1)
                .fontWeight(isProject ? .semibold : .regular)
                .help(folder.id.path)
                .contextMenu {
                    Button("Новая подпапка…") { state.newSubfolder(in: folder.id) }
                    Button("Переименовать…") { state.renameFolder(folder.id) }
                    Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.id]) }
                    Button("Обновить дерево") { state.refresh() }
                    Divider()
                    if isProject {
                        Button("В архив") { state.archiveFolder(folder.id) }
                        Button("Убрать из списка") { state.removeFolderFromSidebar(folder.id) }
                    }
                    Button("Переместить в Корзину…", role: .destructive) { state.trashFolder(folder.id) }
                }
        }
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
                Text(state.activeTab?.isDemo == true ? "демо" : "UTF-8 · Markdown")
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
    Tool("diagram", symbol: "point.3.connected.trianglepath.dotted", help: "Добавить диаграмму Mermaid"),
    Tool("hr", symbol: "minus", help: "Разделитель"),
    Tool("undo", symbol: "arrow.uturn.backward", help: "Отменить"),
    Tool("redo", symbol: "arrow.uturn.forward", help: "Повторить"),
]

/// Кнопка инструмента: иконка или короткая подпись, подсветка активного форматирования.
struct ToolButton: View {
    @EnvironmentObject private var state: AppState
    let tool: Tool
    var onPick: () -> Void = {}

    var body: some View {
        Button {
            onPick()
            state.run(tool.id)
        } label: {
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

private struct InspectorToolGrid: View {
    @EnvironmentObject private var state: AppState
    var onPick: () -> Void = {}

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
            ForEach(tools) { ToolButton(tool: $0, onPick: onPick) }
        }
        .disabled(state.mode == .read)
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
            ForEach(state.inspectorOrder) { section in
                if section != state.inspectorOrder.first { Divider() }
                VStack(alignment: .leading, spacing: 0) {
                    if section == .tools {
                        Text(section.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.top, 10)
                        InspectorToolGrid().padding(10)
                    } else {
                        let isCollapsed = state.collapsedInspectorSections.contains(section)
                        sectionToggle(section, isCollapsed: isCollapsed)
                        if !isCollapsed {
                            if section == .contents { TocList() }
                            else { diagramMenu }
                        }
                    }
                }
            }
            if state.collapsedInspectorSections.contains(.contents) { Spacer(minLength: 0) }
            Divider()
            SettingsButton()
                .padding(10)
        }
    }

    private var diagramMenu: some View {
        Menu {
            DiagramTypeChoices()
        } label: {
            Label("Добавить диаграмму", systemImage: "plus")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
    }

    private func sectionToggle(_ section: InspectorSection, isCollapsed: Bool) -> some View {
        Button { state.toggleInspectorSection(section) } label: {
            HStack {
                Text(section.title)
                Spacer(minLength: 8)
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isCollapsed ? "Свёрнуто" : "Развёрнуто")
        .help(isCollapsed ? "Развернуть раздел" : "Свернуть раздел")
    }
}

/// Компактная панель: колонку инструментов можно свернуть до кнопки с палитрой.
struct CompactInspector: View {
    static let width: CGFloat = 52

    @EnvironmentObject private var state: AppState
    @State private var showToolsPopover = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(state.inspectorOrder) { section in
                if section != state.inspectorOrder.first { Divider() }
                switch section {
                case .tools:
                    if state.compactToolsCollapsed { toolsButton }
                    else { toolColumn }
                case .contents: contentsButton
                case .diagrams: diagramMenu
                }
            }
            if state.compactToolsCollapsed { Spacer(minLength: 0) }
            Divider()
            SettingsButton(compact: true)
                .padding(8)
        }
    }

    private var toolColumn: some View {
        VStack(spacing: 0) {
            compactButton("Свернуть инструменты", symbol: "arrow.down.right.and.arrow.up.left") {
                state.compactToolsCollapsed = true
            }
            Divider()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(tools) { ToolButton(tool: $0) }
                        .disabled(state.mode == .read)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
        }
    }

    private var toolsButton: some View {
        compactButton("Инструменты", symbol: "wrench.and.screwdriver") {
            showToolsPopover.toggle()
        }
        .popover(isPresented: $showToolsPopover, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Инструменты").font(.headline)
                    Spacer()
                    Button {
                        showToolsPopover = false
                        state.compactToolsCollapsed = false
                    } label: {
                        Label("Развернуть", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("Развернуть инструменты в панели")
                }
                InspectorToolGrid { showToolsPopover = false }
                    .environmentObject(state)
            }
            .padding(12)
            .frame(width: 264)
        }
    }

    private var contentsButton: some View {
        compactButton("Содержание", symbol: "list.bullet.indent") {
            state.showTocPopover.toggle()
        }
        .popover(isPresented: $state.showTocPopover, arrowEdge: .leading) {
            TocList { state.showTocPopover = false }
                .environmentObject(state)
                .frame(width: 260, height: 340)
        }
    }

    private var diagramMenu: some View {
        Menu {
            DiagramTypeChoices()
        } label: {
            Label("Добавить диаграмму", systemImage: "point.3.connected.trianglepath.dotted")
                .labelStyle(.iconOnly)
                .frame(maxWidth: .infinity, minHeight: 20)
        }
        .menuIndicator(.hidden)
        .help("Добавить диаграмму")
        .padding(8)
    }

    private func compactButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(maxWidth: .infinity, minHeight: 20)
        }
        .buttonStyle(.bordered)
        .help(title)
        .padding(8)
    }
}

/// Полоса вкладок над документом: плоские прямоугольные вкладки во всю ширину,
/// активная — цветом документа и с тонкой акцентной рамкой, точка — несохранённые правки.
struct TabStrip: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(state.tabs) { tab in
                            TabChip(tab: tab, active: tab.id == state.activeTabID)
                                .id(tab.id)
                        }
                    }
                }
                .onChange(of: state.activeTabID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Divider()
            Button { state.newTab() } label: {
                Label("Новая вкладка", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Новая вкладка")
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
        .help(tab.file?.path ?? (tab.isDemo ? "демо-документ" : tab.title))
    }
}
