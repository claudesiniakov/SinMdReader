import AppKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var updater: Updater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic

    /// Панель, закрытая перетаскиванием края, становится «скрытой».
    private var panelShown: Binding<Bool> {
        Binding(get: { state.panel != .closed },
                set: { shown in
                    guard shown != (state.panel != .closed) else { return }
                    state.panel = shown ? .open : .closed
                })
    }

    private var modeSelection: Binding<EditorMode> {
        Binding(get: { state.mode }, set: { state.setMode($0) })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 190, ideal: 240, max: 360)
        } detail: {
            EditorPane()
        }
        .navigationTitle(state.title)
        .navigationSubtitle(state.subtitle)
        .onChange(of: state.sidebarReveal) { _, file in
            if file != nil { columnVisibility = .all }
        }
        .inspector(isPresented: panelShown) {
            if state.inspectorLayout == .compact {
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
                    .hoverHint(state.shortcutHint(for: .openFolders))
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
                    .hoverHint(state.shortcutHint(for: .save))
                    .disabled(!state.canSave)
                Button {
                    state.setDocumentFontSize(state.documentFontSize - 1)
                } label: {
                    Label(ShortcutAction.decreaseFont.title, systemImage: "textformat.size.smaller")
                        .labelStyle(.iconOnly)
                }
                .hoverHint(state.shortcutHint(for: .decreaseFont))
                .disabled(state.documentFontSize == AppState.documentFontSizes.lowerBound)
                Button {
                    state.setDocumentFontSize(state.documentFontSize + 1)
                } label: {
                    Label(ShortcutAction.increaseFont.title, systemImage: "textformat.size.larger")
                        .labelStyle(.iconOnly)
                }
                .hoverHint(state.shortcutHint(for: .increaseFont))
                .disabled(state.documentFontSize == AppState.documentFontSizes.upperBound)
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
                .hoverHint("Тема: \(state.theme.title.lowercased())")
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
                .hoverHint("Правая панель: \(state.panel.title.lowercased()) (\(state.shortcutBinding(for: .toggleInspector).label) — следующее состояние)")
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
        .sheet(item: $state.tagTarget) { target in
            TagManager(target: target).environmentObject(state)
        }
        .onAppear {
            state.reopenWindow = { openWindow(id: "main") }
            state.openSettingsAction = { openSettings() }
        }
    }
}

private enum SidebarSection: String {
    case folders, notes
}

struct Sidebar: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("sidebarSection") private var section = SidebarSection.folders
    @AppStorage(SidebarTextSize.defaultsKey) private var textSize = SidebarTextSize.regular
    @State private var archiveExpanded = false
    @State private var fileSearch = ""
    @State private var noteSearch = ""
    @State private var selectedTagIDs: Set<UUID> = []
    @State private var selectedNoteTagIDs: Set<UUID> = []
    @State private var collapsedSearchFolders: Set<URL> = []

    private var selection: Binding<URL?> {
        Binding(get: { state.selected }, set: { if let url = $0 { state.openIfFile(url) } })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Раздел левой панели", selection: $section) {
                    Text("Папки").tag(SidebarSection.folders)
                    Text("Заметки").tag(SidebarSection.notes)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Button {
                    if section == .folders { state.openFolder() }
                    else {
                        noteSearch = ""
                        selectedNoteTagIDs.removeAll()
                        state.newNote()
                    }
                } label: {
                    Label(section == .folders ? "Добавить папки…" : "Новая заметка", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .hoverHint(section == .folders ? state.shortcutHint(for: .openFolders) : "Новая заметка")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            searchField
                .font(textSize.font)
            SidebarTagFilter(tags: state.documentTags.definitions,
                             selected: section == .folders ? $selectedTagIDs : $selectedNoteTagIDs,
                             textFont: textSize.font)
                .id(section)

            ScrollViewReader { reader in
                List(selection: selection) {
                    if section == .folders { folderRows }
                    else { noteRows }
                }
                .listStyle(.sidebar)
                .font(textSize.font)
                .transformEnvironment(\.defaultMinListRowHeight) { height in
                    if textSize == .large { height = max(height, 28) }
                }
                .task(id: state.sidebarReveal) {
                    guard let file = state.sidebarReveal else { return }
                    section = .folders
                    if !visibleRoots.contains(where: { $0.fileBranch(to: file) != nil }) {
                        fileSearch = ""
                        selectedTagIDs.removeAll()
                    }
                    collapsedSearchFolders.removeAll()
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    reader.scrollTo(file, anchor: .center)
                    state.sidebarReveal = nil
                }
            }
        }
        .onChange(of: fileSearch) { _, _ in collapsedSearchFolders.removeAll() }
        .onChange(of: selectedTagIDs) { _, _ in collapsedSearchFolders.removeAll() }
        .onChange(of: state.documentTags.definitions.map(\.id)) { _, ids in
            selectedTagIDs.formIntersection(ids)
            selectedNoteTagIDs.formIntersection(ids)
        }
        .onChange(of: section, initial: true) { _, newSection in
            if newSection == .notes { state.refreshNotes() }
        }
    }

    private var fileQuery: String { fileSearch.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var visibleRoots: [FileNode] {
        let query = fileQuery
        return state.projects.compactMap {
            state.documentTags.filteredTree($0.root, query: query, ids: selectedTagIDs)
        }
    }

    @ViewBuilder private var folderRows: some View {
        let searching = !fileQuery.isEmpty || !selectedTagIDs.isEmpty
        let roots = visibleRoots
        if searching && roots.isEmpty {
            Text(selectedTagIDs.isEmpty ? "Файлы не найдены" : "Нет совпадений").foregroundStyle(.secondary)
        } else if !searching && state.projects.isEmpty && state.archivedFolders.isEmpty {
            Text("Добавьте папку с Markdown-файлами.").foregroundStyle(.secondary)
        }
        ForEach(roots) { folder in
            SidebarFolderRow(folder: folder, isProject: true,
                             collapsedSearchFolders: searching ? $collapsedSearchFolders : nil,
                             showExtensions: !fileQuery.isEmpty)
        }
        if !searching && !state.archivedFolders.isEmpty {
            DisclosureGroup(isExpanded: $archiveExpanded) {
                ForEach(state.archivedFolders, id: \.self) { folder in
                    HStack {
                        Label(folder.lastPathComponent, systemImage: "folder")
                            .lineLimit(1)
                            .help(folder.path)
                        Spacer()
                        SidebarTagMarkers(matches: state.documentTags.matches(at: folder))
                        Button { state.addFolders([folder], openFirst: false) } label: {
                            Label("Вернуть из архива", systemImage: "arrow.uturn.backward")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .hoverHint("Вернуть из архива")
                    }
                    .contextMenu {
                        Button("Вернуть из архива") { state.addFolders([folder], openFirst: false) }
                        Button("Теги…") { state.tagTarget = DocumentTagTarget(url: folder, kind: .folder) }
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

    @ViewBuilder private var noteRows: some View {
        let query = noteSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = state.notes.filter { note in
            (query.isEmpty || note.title.localizedStandardContains(query)) &&
                (selectedNoteTagIDs.isEmpty || !state.documentTags.directIDs(at: note.id).isDisjoint(with: selectedNoteTagIDs))
        }
        if matching.isEmpty {
            Text(query.isEmpty && selectedNoteTagIDs.isEmpty ? "Заметок пока нет" : "Заметки не найдены")
                .foregroundStyle(.secondary)
        }
        ForEach(matching) { note in
            HStack {
                Label(note.title, systemImage: "note.text").lineLimit(1)
                Spacer(minLength: 4)
                SidebarTagMarkers(matches: state.documentTags.matches(at: note.id, inheriting: false))
            }
            .contentShape(Rectangle())
            .tag(note.id)
            .contextMenu {
                Button("Теги…") { state.tagTarget = DocumentTagTarget(url: note.id, kind: .note) }
                Button("Переименовать…") { state.renameNote(note) }
                Divider()
                Button("Переместить в Корзину…", role: .destructive) { state.trashNote(note) }
            }
        }
    }

    private var searchField: some View {
        let search = section == .folders ? $fileSearch : $noteSearch
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(section == .folders ? "Поиск по файлам" : "Поиск по заметкам", text: search)
                .textFieldStyle(.plain)
                .onExitCommand { search.wrappedValue = "" }
            if !search.wrappedValue.isEmpty {
                Button { search.wrappedValue = "" } label: {
                    Label("Очистить поиск", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .hoverHint("Очистить поиск")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

private struct SidebarFolderRow: View {
    @EnvironmentObject private var state: AppState
    let folder: FileNode
    var isProject = false
    var collapsedSearchFolders: Binding<Set<URL>>? = nil
    var showExtensions = false

    private var expanded: Binding<Bool> {
        if let collapsedSearchFolders {
            return Binding(get: { !collapsedSearchFolders.wrappedValue.contains(folder.id) }, set: { expanded in
                if expanded { collapsedSearchFolders.wrappedValue.remove(folder.id) }
                else { collapsedSearchFolders.wrappedValue.insert(folder.id) }
            })
        }
        return Binding(get: { state.isFolderExpanded(folder.id, byDefault: isProject) },
                       set: { state.setFolderExpanded(folder.id, $0) })
    }

    var body: some View {
        DisclosureGroup(isExpanded: expanded) {
            ForEach(folder.children ?? []) { node in
                if node.isDirectory {
                    SidebarFolderRow(folder: node, collapsedSearchFolders: collapsedSearchFolders,
                                     showExtensions: showExtensions)
                } else {
                    HStack {
                        Label(showExtensions ? node.name : node.id.deletingPathExtension().lastPathComponent,
                              systemImage: "text.document")
                            .lineLimit(1)
                            .help(node.id.path)
                        Spacer(minLength: 4)
                        SidebarTagMarkers(matches: state.documentTags.matches(at: node.id))
                    }
                    .contentShape(Rectangle())
                    .tag(node.id)
                    .id(node.id)
                    .contextMenu {
                        Button("Теги…") { state.tagTarget = DocumentTagTarget(url: node.id) }
                        Button("Переименовать…") { state.renameFile(node.id) }
                    }
                }
            }
        } label: {
            HStack {
                Label(folder.name, systemImage: expanded.wrappedValue ? "folder.fill" : "folder")
                    .lineLimit(1)
                    .fontWeight(isProject ? .semibold : .regular)
                    .hoverHint(folder.id.path)
                Spacer(minLength: 4)
                SidebarTagMarkers(matches: state.documentTags.matches(at: folder.id))
            }
            .contentShape(Rectangle())
            .contextMenu {
                Button("Новая подпапка…") { state.newSubfolder(in: folder.id) }
                Button("Теги…") { state.tagTarget = DocumentTagTarget(url: folder.id, kind: .folder) }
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
            if state.isDocumentFindVisible {
                DocumentFindBar()
                Divider()
            }
            if state.activeTab == nil {
                ContentUnavailableView("Нет открытых документов", systemImage: "doc")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EditorWebView(editor: state.editor)
            }
            Divider()
            HStack(spacing: 14) {
                if let address = state.hoveredLinkAddress {
                    Text(verbatim: address)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if state.activeTab != nil {
                    Text("\(state.words) слов")
                    Text("\(state.markdown.count) символов")
                    Text("≈ \(max(1, state.words / 200)) мин чтения")
                    Text(state.mode.title)
                    Spacer()
                } else {
                    Spacer()
                }
                if state.isDirty { Label("не сохранено", systemImage: "circle.fill").labelStyle(.titleAndIcon) }
                if let tab = state.activeTab { Text(tab.isDemo ? "демо" : tab.isNote ? "Заметка" : "UTF-8 · Markdown") }
                if let badge = updater.badge {
                    Button { updater.showSheet = true } label: {
                        Label(badge, systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .hoverHint("Подробности и установка обновления")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 24)
        }
    }
}

private struct DocumentFindBar: View {
    @EnvironmentObject private var state: AppState
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Найти в документе", text: $state.documentFindQuery)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onKeyPress(keys: [.return], phases: .down) { keyPress in
                    state.moveDocumentFind(by: keyPress.modifiers.contains(.shift) ? -1 : 1)
                    return .handled
                }
                .onSubmit { state.moveDocumentFind(by: 1) }

            if !state.documentFindQuery.isEmpty, let result = state.documentFindResult {
                Text(result.total == 0 ? "Не найдено" : "\(result.position) из \(result.total)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Group {
                Button { state.moveDocumentFind(by: -1) } label: {
                    Label("Предыдущее совпадение", systemImage: "chevron.up").labelStyle(.iconOnly)
                }
                .hoverHint("Предыдущее совпадение (⇧↩)")
                Button { state.moveDocumentFind(by: 1) } label: {
                    Label("Следующее совпадение", systemImage: "chevron.down").labelStyle(.iconOnly)
                }
                .hoverHint("Следующее совпадение (↩)")
            }
            .disabled((state.documentFindResult?.total ?? 0) == 0)

            Button { state.closeDocumentFind() } label: {
                Label("Закрыть поиск", systemImage: "xmark").labelStyle(.iconOnly)
            }
            .hoverHint("Закрыть поиск (Esc)")
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .onChange(of: state.documentFindFocus, initial: true) { _, _ in searchFocused = true }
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
        .hoverHint(tool.help)
    }
}

private struct InspectorToolGrid: View {
    @EnvironmentObject private var state: AppState
    var onPick: () -> Void = {}

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
            ForEach(tools) { ToolButton(tool: $0, onPick: onPick) }
        }
        .disabled(state.mode == .read || state.activeTabID == nil)
    }
}

struct TocList: View {
    @EnvironmentObject private var state: AppState
    var onPick: () -> Void = {}

    var body: some View {
        if state.toc.isEmpty {
            Text(state.activeTabID == nil ? "Нет открытого документа" : "В документе нет заголовков")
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
            InspectorFooter()
        }
    }

    private var diagramMenu: some View {
        Menu {
            DiagramTypeChoices()
        } label: {
            Label("Добавить диаграмму", systemImage: "plus")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(state.activeTabID == nil)
        .hoverHint("Выбрать тип диаграммы")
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
        .hoverHint(isCollapsed ? "Развернуть раздел" : "Свернуть раздел")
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
            InspectorFooter(compact: true)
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
                        .disabled(state.mode == .read || state.activeTabID == nil)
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
                    .hoverHint("Развернуть инструменты в панели")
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
        .disabled(state.activeTabID == nil)
        .hoverHint("Добавить диаграмму")
        .padding(8)
    }

    private func compactButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(maxWidth: .infinity, minHeight: 20)
        }
        .buttonStyle(.bordered)
        .hoverHint(title)
        .padding(8)
    }
}

private struct InspectorFooter: View {
    @EnvironmentObject private var state: AppState
    var compact = false

    var body: some View {
        VStack(spacing: 5) {
            outputButton("Печать", symbol: "printer", action: .print)
            outputButton("Экспорт PDF", symbol: "square.and.arrow.up", action: .pdf)
            SettingsButton(compact: compact)
        }
        .padding(compact ? 8 : 10)
    }

    private func outputButton(_ title: String, symbol: String, action: DocumentOutputAction) -> some View {
        Button { state.outputDocument(action) } label: {
            if compact {
                Label(title, systemImage: symbol)
                    .labelStyle(.iconOnly)
                    .frame(maxWidth: .infinity, minHeight: 20)
            } else {
                Label(title, systemImage: symbol)
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .hoverHint("\(title) (\(state.shortcutBinding(for: action.shortcutAction).label))")
        .disabled(state.activeTabID == nil || state.isPreparingOutput)
    }
}

/// Полоса вкладок над документом: плоские прямоугольные вкладки во всю ширину,
/// активная — цветом документа и с тонкой акцентной рамкой, точка — несохранённые правки.
struct TabStrip: View {
    @EnvironmentObject private var state: AppState
    private let newTabButtonID = "newTabButton"
    private let newTabButtonWidth: CGFloat = 32

    private struct NewTabButtonBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }

        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = nextValue() ?? value
        }
    }

    private var newTabButton: some View {
        Button { state.newTab() } label: {
            Label("Новая вкладка", systemImage: "plus")
                .labelStyle(.iconOnly)
                .frame(width: newTabButtonWidth, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHint(state.shortcutHint(for: .newTab))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(state.tabs) { tab in
                        TabChip(tab: tab, active: tab.id == state.activeTabID)
                            .id(tab.id)
                    }
                    // При прокрутке до конца оставляем место для кнопки за последней вкладкой.
                    Color.clear
                        .frame(width: newTabButtonWidth, height: 28)
                        .anchorPreference(key: NewTabButtonBounds.self, value: .bounds) { $0 }
                        .id(newTabButtonID)
                }
            }
            .overlayPreferenceValue(NewTabButtonBounds.self) { anchor in
                GeometryReader { viewport in
                    if let anchor {
                        let lastTabEdge = viewport[anchor].minX
                        let rightEdge = viewport.size.width - newTabButtonWidth
                        newTabButton
                            .frame(height: viewport.size.height)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .offset(x: max(0, min(lastTabEdge, rightEdge)))
                    }
                }
            }
            .onChange(of: state.activeTabID) { _, id in
                guard let id else { return }
                if id == state.tabs.last?.id {
                    proxy.scrollTo(newTabButtonID, anchor: .trailing)
                } else {
                    proxy.scrollTo(id)
                }
            }
        }
        // Иначе ScrollView в VStack тянется по высоте и растягивает вкладки на всё окно.
        .fixedSize(horizontal: false, vertical: true)
        // Непрозрачный цвет, а не материал: в снимках изнутри приложения материалы рисуются чёрным.
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct TabDragPayload: Codable, Transferable {
    let id: DocumentTab.ID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.claudesiniakov.sinmdreader.tab", conformingTo: .data))
            .visibility(.ownProcess)
    }
}

struct TabChip: View {
    @EnvironmentObject private var state: AppState
    @State private var isDropTargeted = false
    let tab: DocumentTab
    let active: Bool

    var body: some View {
        HStack(spacing: 8) {
            if tab.isNote {
                Image(systemName: "note.text").foregroundStyle(.secondary)
            }
            Text(tab.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: active ? 250 : 185, alignment: .leading)
                .help(tab.file?.path ?? (tab.isDemo ? "демо-документ" : tab.title))
                .foregroundStyle(active ? .primary : .secondary)
                .draggable(TabDragPayload(id: tab.id))
            if active, let file = tab.file {
                TabTagIndicator(matches: state.documentTags.matches(at: file, inheriting: !tab.isNote), isNote: tab.isNote)
                    .id(tab.id)
            }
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
            .hoverHint(state.shortcutHint(for: .closeTab))
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxHeight: .infinity)
        .background(isDropTargeted ? Color.accentColor.opacity(0.13) : .clear)
        .background(active ? Color(nsColor: .textBackgroundColor) : .clear)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 0.5)
                .allowsHitTesting(false)
        }
        .overlay {
            if active || isDropTargeted {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: isDropTargeted ? 2 : 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { state.activate(tab.id) }
        .dropDestination(for: TabDragPayload.self) { payloads, _ in
            guard let source = payloads.first else { return false }
            return state.moveTab(source.id, to: tab.id)
        } isTargeted: { isDropTargeted = $0 }
        .contextMenu {
            if let file = tab.file {
                Button("Теги…") { state.tagTarget = DocumentTagTarget(url: file, kind: tab.isNote ? .note : .file) }
                if !tab.isNote, state.sidebarBranch(to: file) != nil {
                    Button("Показать в дереве") { state.revealTabInSidebar(tab) }
                }
            }
            Button("Закрыть") { state.closeTab(tab.id) }
            Button("Закрыть остальные") { state.closeOtherTabs(tab.id) }
        }
    }
}
