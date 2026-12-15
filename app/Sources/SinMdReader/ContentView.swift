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
                .background(state.appearanceStyle.panelColor ?? .clear)
                .navigationSplitViewColumnWidth(min: 190, ideal: 240, max: 420)
        } detail: {
            EditorPane()
        }
        .navigationTitle(state.title)
        .navigationSubtitle(state.subtitle)
        .onChange(of: state.sidebarReveal) { _, request in
            if request != nil { columnVisibility = .all }
        }
        .inspector(isPresented: panelShown) {
            if state.inspectorLayout == .compact {
                CompactInspector()
                    .background(state.appearanceStyle.panelColor ?? .clear)
                    .inspectorColumnWidth(CompactInspector.width)
            } else {
                InspectorPane()
                    .background(state.appearanceStyle.panelColor ?? .clear)
                    .inspectorColumnWidth(min: 220, ideal: 264, max: 380)
            }
        }
        .tint(state.appearanceStyle.panelColor == nil ? nil : state.appearanceStyle.preview.accent)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if state.isPlainText {
                    Label(L10n.text("Текст"), systemImage: "doc.plaintext")
                } else {
                    Picker(L10n.text("Режим"), selection: modeSelection) {
                        ForEach(EditorMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 270)
                }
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
                    Picker(L10n.text("Тема"), selection: $state.theme) {
                        ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: state.dark ? "sun.max" : "moon")
                } primaryAction: {
                    state.toggleTheme()
                }
                .hoverHint("\(state.theme.title) · \(state.appearanceStyle.title)")
                Menu {
                    Picker(L10n.text("Правая панель"), selection: $state.panel) {
                        ForEach(PanelState.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: state.panel.symbol)
                } primaryAction: {
                    state.panel = state.panel.next
                }
                .hoverHint(L10n.text("Правая панель: \(state.panel.title.lowercased()) (\(state.shortcutBinding(for: .toggleInspector).label) — следующее состояние)"))
            }
        }
        .alert("SinMdReader", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) {
            Button(L10n.text("ОК")) { state.message = nil }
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
    @AppStorage(SidebarDensity.defaultsKey) private var density = SidebarDensity.compact
    @State private var archiveExpanded = false
    @State private var fileSearch = ""
    @State private var noteSearch = ""
    @State private var selectedTagIDs: Set<UUID> = []
    @State private var selectedNoteTagIDs: Set<UUID> = []
    @State private var collapsedSearchFolders: Set<URL> = []
    @State private var collapsedNoteSearchFolders: Set<URL> = []
    @State private var noteDrag: NoteDrag?

    private var selection: Binding<URL?> {
        Binding(get: { state.selected }, set: { if let url = $0 { state.openIfFile(url) } })
    }

    private var scrollTarget: URL? {
        switch (section, state.sidebarReveal) {
        case (.folders, .file(let url)?) where collapsedSearchFolders.isEmpty &&
            visibleRoots.contains(where: { $0.fileBranch(to: url) != nil }): url
        case (.notes, .note(let url)?) where noteSearch.isEmpty && selectedNoteTagIDs.isEmpty: url
        default: nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker(L10n.text("Раздел левой панели"), selection: $section) {
                    Text(L10n.text("Папки")).tag(SidebarSection.folders)
                    Text(L10n.text("Заметки")).tag(SidebarSection.notes)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if section == .folders {
                    Button { state.openFolder() } label: {
                        Label(L10n.text("Добавить папки…"), systemImage: "plus").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .hoverHint(state.shortcutHint(for: .openFolders))
                } else {
                    Menu {
                        Button(L10n.text("Новая заметка")) { state.newNote() }
                        Button(L10n.text("Новая папка…")) {
                            if state.newNotesFolder() { resetNoteFilters() }
                        }
                    } label: {
                        Label(L10n.text("Добавить заметку или папку"), systemImage: "plus").labelStyle(.iconOnly)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .hoverHint(L10n.text("Добавить заметку или папку"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            SidebarTagFilter(tags: state.documentTags.definitions,
                             selected: section == .folders ? $selectedTagIDs : $selectedNoteTagIDs,
                             textFont: textSize.font) {
                searchField.font(textSize.font)
            }
            .id(section)

            ScrollViewReader { reader in
                List(selection: selection) {
                    if section == .folders { folderRows }
                    else { noteRows }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(state.appearanceStyle.panelColor == nil ? .automatic : .hidden)
                .font(textSize.font)
                .transformEnvironment(\.defaultMinListRowHeight) { height in
                    // Системный список добавляет собственные отступы вокруг содержимого строки.
                    if density == .compact { height = textSize == .large ? 24 : 18 }
                    else if textSize == .large { height = max(height, 28) }
                }
                .task(id: scrollTarget) {
                    guard let target = scrollTarget else { return }
                    await Task.yield()
                    guard !Task.isCancelled, target == scrollTarget else { return }
                    reader.scrollTo(target, anchor: .center)
                    state.sidebarReveal = nil
                }
            }
        }
        .onChange(of: state.sidebarReveal, initial: true) { _, request in
            if let request {
                switch request {
                case .file(let file):
                    section = .folders
                    if !visibleRoots.contains(where: { $0.fileBranch(to: file) != nil }) {
                        fileSearch = ""
                        selectedTagIDs.removeAll()
                    }
                    collapsedSearchFolders.removeAll()
                case .note:
                    resetNoteFilters()
                    collapsedNoteSearchFolders.removeAll()
                    section = .notes
                }
            }
        }
        .onChange(of: fileSearch) { _, _ in collapsedSearchFolders.removeAll() }
        .onChange(of: selectedTagIDs) { _, _ in collapsedSearchFolders.removeAll() }
        .onChange(of: noteSearch) { _, _ in collapsedNoteSearchFolders.removeAll() }
        .onChange(of: selectedNoteTagIDs) { _, _ in collapsedNoteSearchFolders.removeAll() }
        .onChange(of: state.documentTags.definitions.map(\.id)) { _, ids in
            selectedTagIDs.formIntersection(ids)
            selectedNoteTagIDs.formIntersection(ids)
        }
        .onChange(of: section, initial: true) { _, newSection in
            if newSection == .notes { state.refreshNotes() }
        }
    }

    private func resetNoteFilters() {
        noteSearch = ""
        selectedNoteTagIDs.removeAll()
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
            Text(selectedTagIDs.isEmpty ? L10n.text("Файлы не найдены") : L10n.text("Нет совпадений")).foregroundStyle(.secondary)
        } else if !searching && state.projects.isEmpty && state.archivedFolders.isEmpty {
            Text(L10n.text("Добавьте папку с Markdown-файлами.")).foregroundStyle(.secondary)
        }
        treeRows(roots, isNotes: false, collapsedSearchFolders: searching ? $collapsedSearchFolders : nil,
                 showExtensions: !fileQuery.isEmpty)
        if !searching && !state.archivedFolders.isEmpty {
            DisclosureGroup(isExpanded: $archiveExpanded) {
                ForEach(state.archivedFolders, id: \.self) { folder in
                    HStack {
                        SidebarTaggedRow(matches: state.documentTags.matches(at: folder), density: density) {
                            SidebarName(folder.lastPathComponent, systemImage: "folder",
                                        font: textSize.font, density: density, path: folder.path)
                        }
                        Button { state.addFolders([folder], openFirst: false) } label: {
                            Label(L10n.text("Вернуть из архива"), systemImage: "arrow.uturn.backward")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .hoverHint(L10n.text("Вернуть из архива"))
                    }
                    .contextMenu {
                        Button(L10n.text("Вернуть из архива")) { state.addFolders([folder], openFirst: false) }
                        Button(L10n.text("Теги…")) { state.tagTarget = DocumentTagTarget(url: folder, kind: .folder) }
                        Button(L10n.text("Переименовать…")) { state.renameFolder(folder) }
                        Button(L10n.text("Показать в Finder")) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        Divider()
                        Button(L10n.text("Убрать из списка")) { state.removeFolderFromSidebar(folder) }
                        Button(L10n.text("Переместить в Корзину…"), role: .destructive) { state.trashFolder(folder) }
                    }
                }
            } label: {
                Label(L10n.text("Архив"), systemImage: "archivebox")
            }
        }
    }

    @ViewBuilder private var noteRows: some View {
        let query = noteSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtering = !query.isEmpty || !selectedNoteTagIDs.isEmpty
        let accepts: ((URL) -> Bool)? = selectedNoteTagIDs.isEmpty ? nil : { url in
            !url.hasDirectoryPath && !state.documentTags.directIDs(at: url).isDisjoint(with: selectedNoteTagIDs)
        }
        let rows = state.notesTree?.matchingFileNames(query, accepts: accepts)?.children ?? []
        if rows.isEmpty {
            Text(filtering ? L10n.text("Заметки не найдены") : L10n.text("Заметок пока нет"))
                .foregroundStyle(.secondary)
        }
        treeRows(rows, isNotes: true, collapsedSearchFolders: filtering ? $collapsedNoteSearchFolders : nil)
    }

    private func expansion(for folder: URL, defaultExpanded: Bool, duringSearch collapsed: Binding<Set<URL>>?) -> Binding<Bool> {
        if let collapsed {
            return Binding(get: { !collapsed.wrappedValue.contains(folder) }, set: { expanded in
                if expanded { collapsed.wrappedValue.remove(folder) }
                else { collapsed.wrappedValue.insert(folder) }
            })
        }
        return Binding(get: { state.isFolderExpanded(folder, byDefault: defaultExpanded) },
                       set: { state.setFolderExpanded(folder, $0) })
    }

    private func treeRows(_ roots: [FileNode], isNotes: Bool, collapsedSearchFolders: Binding<Set<URL>>?,
                          showExtensions: Bool = false) -> some View {
        ForEach(roots) { root in
            let rows = root.visibleRows { node, depth in
                expansion(for: node.id, defaultExpanded: !isNotes && depth == 0,
                          duringSearch: collapsedSearchFolders).wrappedValue
            }
            ForEach(rows) { row in
                let node = row.node
                if node.isDirectory {
                    let isProject = !isNotes && row.depth == 0
                    SidebarFolderRow(folder: node, depth: row.depth, isProject: isProject, isNotes: isNotes,
                                     textFont: textSize.font, density: density, noteDrag: $noteDrag,
                                     expanded: expansion(for: node.id, defaultExpanded: isProject,
                                                         duringSearch: collapsedSearchFolders),
                                     resetNoteFilters: resetNoteFilters)
                } else if isNotes {
                    SidebarNoteRow(note: Note(id: node.id), textFont: textSize.font, depth: row.depth,
                                   density: density, noteDrag: $noteDrag)
                } else {
                    SidebarTaggedRow(matches: state.documentTags.matches(at: node.id),
                                     density: density,
                                     isSelected: state.selected == node.id) {
                        SidebarName(showExtensions ? node.name : node.id.deletingPathExtension().lastPathComponent,
                                    systemImage: "text.document", font: textSize.font, density: density, path: node.id.path)
                    }
                    .modifier(SidebarTreeIndent(depth: row.depth, density: density))
                    .tag(node.id)
                    .id(node.id)
                    .contextMenu {
                        Button(L10n.text("Теги…")) { state.tagTarget = DocumentTagTarget(url: node.id) }
                        Button(L10n.text("Переименовать…")) { state.renameFile(node.id) }
                    }
                }
            }
        }
    }

    private var searchField: some View {
        let search = section == .folders ? $fileSearch : $noteSearch
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(section == .folders ? L10n.text("Поиск по файлам") : L10n.text("Поиск по заметкам"), text: search)
                .textFieldStyle(.plain)
                .onExitCommand { search.wrappedValue = "" }
            if !search.wrappedValue.isEmpty {
                Button { search.wrappedValue = "" } label: {
                    Label(L10n.text("Очистить поиск"), systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .hoverHint(L10n.text("Очистить поиск"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary)
                .allowsHitTesting(false)
        }
    }
}

private struct SidebarTreeIndent: ViewModifier {
    let depth: Int
    let density: SidebarDensity
    var showsDisclosure = false

    func body(content: Content) -> some View {
        content
            .padding(.leading, CGFloat(depth + (showsDisclosure ? 0 : 1)) * density.indent)
            .overlay(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(0..<depth, id: \.self) { _ in
                        Rectangle()
                            .fill(Color.secondary.opacity(0.25))
                            .frame(width: 1)
                            .frame(width: density.indent)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
    }
}

private struct SidebarTaggedRow<RowLabel: View>: View {
    @Environment(\.defaultMinListRowHeight) private var minimumRowHeight
    @State private var isHovered = false
    let matches: [DocumentTagMatch]
    let density: SidebarDensity
    var isSelected = false
    @ViewBuilder let label: () -> RowLabel

    var body: some View {
        HStack(spacing: 0) {
            label()
            Spacer(minLength: 4)
            SidebarTagMarkers(matches: isHovered || isSelected ? matches : matches.filter(\.isDirect))
        }
        .padding(.vertical, density == .compact ? 0 : 2)
        .frame(maxWidth: .infinity, minHeight: minimumRowHeight, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

private struct SidebarName: View {
    let name: String
    let symbol: String
    let font: Font?
    let density: SidebarDensity
    let path: String?

    init(_ name: String, systemImage: String, font: Font?, density: SidebarDensity, path: String? = nil) {
        self.name = name
        symbol = systemImage
        self.font = font
        self.density = density
        self.path = path
    }

    var body: some View {
        label.hoverHint(path.map { "\(name) · \($0)" } ?? name)
    }

    @ViewBuilder private var label: some View {
        if density == .compact {
            HStack(spacing: 4) {
                icon.font(font).accessibilityHidden(true)
                title
            }
        } else {
            Label {
                title
            } icon: {
                icon
            }
        }
    }

    private var title: some View {
        Text(verbatim: name).font(font).lineLimit(1)
    }

    private var icon: some View {
        Image(systemName: symbol)
            .foregroundStyle(symbol.hasPrefix("folder") ? Color.accentColor : Color.secondary)
    }
}

private struct SidebarNoteRow: View {
    @EnvironmentObject private var state: AppState
    let note: Note
    let textFont: Font?
    let depth: Int
    let density: SidebarDensity
    @Binding var noteDrag: NoteDrag?

    var body: some View {
        SidebarTaggedRow(matches: state.documentTags.matches(at: note.id, inheriting: false), density: density) {
            SidebarName(note.title, systemImage: "note.text", font: textFont, density: density)
        }
        .modifier(SidebarTreeIndent(depth: depth, density: density))
        .onDrag {
            let drag = NoteDrag(url: note.id)
            noteDrag = drag
            return drag.itemProvider()
        }
        .modifier(NoteDropTarget(url: note.id, isFolder: false, drag: $noteDrag) { source, after in
            state.placeNote(source, nextTo: note.id, after: after)
        })
        .tag(note.id)
        .id(note.id)
        .contextMenu {
            Button(L10n.text("Теги…")) { state.tagTarget = DocumentTagTarget(url: note.id, kind: .note) }
            Button(L10n.text("Переименовать…")) { state.renameNote(note) }
            let currentFolder = note.id.deletingLastPathComponent().path
            let folders = state.notesTree?.folders.filter { $0.id.path != currentFolder } ?? []
            let rootDepth = state.notesStore.root.pathComponents.count
            if !folders.isEmpty {
                Menu(L10n.text("Переместить в папку")) {
                    ForEach(folders) { folder in
                        let relative = folder.id.pathComponents.dropFirst(rootDepth)
                        Button(relative.isEmpty ? L10n.text("В корень заметок") : relative.joined(separator: " / ")) {
                            state.moveNote(note, to: folder.id)
                        }
                    }
                }
            }
            Divider()
            Button(L10n.text("Переместить в Корзину…"), role: .destructive) { state.trashNote(note) }
        }
    }
}

private struct SidebarFolderRow: View {
    @EnvironmentObject private var state: AppState
    let folder: FileNode
    let depth: Int
    let isProject: Bool
    let isNotes: Bool
    let textFont: Font?
    let density: SidebarDensity
    @Binding var noteDrag: NoteDrag?
    @Binding var expanded: Bool
    let resetNoteFilters: () -> Void

    var body: some View {
        if isNotes {
            row
                .modifier(NoteDropTarget(url: folder.id, isFolder: true, drag: $noteDrag) { source, _ in
                    if state.moveNote(Note(id: source), to: folder.id), !expanded { expanded = true }
                })
        } else {
            row
        }
    }

    private var row: some View {
        Button {
            expanded.toggle()
        } label: {
            SidebarTaggedRow(matches: isNotes ? [] : state.documentTags.matches(at: folder.id), density: density) {
                HStack(spacing: 0) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: density.indent)
                        .accessibilityHidden(true)
                    SidebarName(folder.name, systemImage: expanded ? "folder.fill" : "folder",
                                font: textFont, density: density, path: folder.id.path)
                        .fontWeight(isProject ? .semibold : .regular)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded ? L10n.text("Развёрнута") : L10n.text("Свёрнута"))
        .modifier(SidebarTreeIndent(depth: depth, density: density, showsDisclosure: true))
        .selectionDisabled()
        .contextMenu {
            if isNotes {
                Button(L10n.text("Новая заметка")) { state.newNote(in: folder.id) }
                Button(L10n.text("Новая подпапка…")) {
                    if state.newNotesFolder(in: folder.id) { resetNoteFilters() }
                }
                Button(L10n.text("Переименовать…")) { state.renameNotesFolder(folder.id) }
            } else {
                Button(L10n.text("Новая подпапка…")) { state.newSubfolder(in: folder.id) }
                Button(L10n.text("Теги…")) { state.tagTarget = DocumentTagTarget(url: folder.id, kind: .folder) }
                Button(L10n.text("Переименовать…")) { state.renameFolder(folder.id) }
                Button(L10n.text("Показать в Finder")) { NSWorkspace.shared.activateFileViewerSelecting([folder.id]) }
                Button(L10n.text("Обновить дерево")) { state.refresh() }
                if isProject {
                    Divider()
                    Button(L10n.text("В архив")) { state.archiveFolder(folder.id) }
                    Button(L10n.text("Убрать из списка")) { state.removeFolderFromSidebar(folder.id) }
                }
            }
            Divider()
            Button(L10n.text("Переместить в Корзину…"), role: .destructive) { state.trashFolder(folder.id) }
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
            if state.isDocumentFindVisible && state.canUseDocument {
                DocumentFindBar()
                Divider()
            }
            if state.activeTab == nil {
                ContentUnavailableView(L10n.text("Нет открытых документов"), systemImage: "doc")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.canUseDocument {
                EditorWebView(editor: state.editor)
            } else {
                ProgressView(L10n.text("Открываем файл…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 14) {
                if let address = state.hoveredLinkAddress {
                    Text(verbatim: address)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if state.canUseDocument && !state.isPlainText {
                    let words = state.words
                    let wordCount = words.formatted(.number.locale(L10n.locale))
                    Text(L10n.count(words, one: "\(wordCount) слово", few: "\(wordCount) слова", many: "\(wordCount) слов"))
                    if words > 0 || !state.markdown.allSatisfy(\.isWhitespace) {
                        let characters = state.markdown.count
                        let characterCount = characters.formatted(.number.locale(L10n.locale))
                        Text(L10n.count(characters, one: "\(characterCount) символ", few: "\(characterCount) символа",
                                        many: "\(characterCount) символов"))
                    }
                    if words > 0 {
                        Text(L10n.text("≈ \(max(1, words / 200)) мин чтения"))
                    }
                    Spacer()
                } else {
                    Spacer()
                }
                if state.isDirty { Label(L10n.text("не сохранено"), systemImage: "circle.fill").labelStyle(.titleAndIcon) }
                if let tab = state.activeTab {
                    if tab.isPlainText { Text(L10n.text("UTF-8 · Текст")) }
                    else { Text(tab.isDemo ? L10n.text("демо") : tab.isNote ? L10n.text("Заметка") : "UTF-8 · Markdown") }
                }
                if let badge = updater.badge {
                    Button { updater.showSheet = true } label: {
                        Label(badge, systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .hoverHint(L10n.text("Подробности и установка обновления"))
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
            TextField(L10n.text("Найти в документе"), text: $state.documentFindQuery)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onKeyPress(keys: [.return], phases: .down) { keyPress in
                    state.moveDocumentFind(by: keyPress.modifiers.contains(.shift) ? -1 : 1)
                    return .handled
                }
                .onSubmit { state.moveDocumentFind(by: 1) }

            if !state.documentFindQuery.isEmpty, let result = state.documentFindResult {
                Text(result.total == 0 ? L10n.text("Не найдено") : L10n.text("\(result.position) из \(result.total)"))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Group {
                Button { state.moveDocumentFind(by: -1) } label: {
                    Label(L10n.text("Предыдущее совпадение"), systemImage: "chevron.up").labelStyle(.iconOnly)
                }
                .hoverHint(L10n.text("Предыдущее совпадение (⇧↩)"))
                Button { state.moveDocumentFind(by: 1) } label: {
                    Label(L10n.text("Следующее совпадение"), systemImage: "chevron.down").labelStyle(.iconOnly)
                }
                .hoverHint(L10n.text("Следующее совпадение (↩)"))
            }
            .disabled((state.documentFindResult?.total ?? 0) == 0)

            Button { state.closeDocumentFind() } label: {
                Label(L10n.text("Закрыть поиск"), systemImage: "xmark").labelStyle(.iconOnly)
            }
            .hoverHint(L10n.text("Закрыть поиск (Esc)"))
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
    Tool("h1", label: "H1", help: L10n.text("Заголовок 1")),
    Tool("h2", label: "H2", help: L10n.text("Заголовок 2")),
    Tool("h3", label: "H3", help: L10n.text("Заголовок 3")),
    Tool("p", label: "¶", help: L10n.text("Обычный текст")),
    Tool("bold", symbol: "bold", help: L10n.text("Жирный")),
    Tool("italic", symbol: "italic", help: L10n.text("Курсив")),
    Tool("strike", symbol: "strikethrough", help: L10n.text("Зачёркнутый")),
    Tool("code", symbol: "chevron.left.forwardslash.chevron.right", help: L10n.text("Код в строке")),
    Tool("link", symbol: "link", help: L10n.text("Ссылка")),
    Tool("quote", symbol: "text.quote", help: L10n.text("Цитата")),
    Tool("ul", symbol: "list.bullet", help: L10n.text("Маркированный список")),
    Tool("ol", symbol: "list.number", help: L10n.text("Нумерованный список")),
    Tool("task", symbol: "checklist", help: L10n.text("Список задач")),
    Tool("codeblock", symbol: "curlybraces", help: L10n.text("Блок кода")),
    Tool("table", symbol: "tablecells", help: L10n.text("Таблица")),
    Tool("diagram", symbol: "point.3.connected.trianglepath.dotted", help: L10n.text("Добавить диаграмму Mermaid")),
    Tool("hr", symbol: "minus", help: L10n.text("Разделитель")),
    Tool("undo", symbol: "arrow.uturn.backward", help: L10n.text("Отменить")),
    Tool("redo", symbol: "arrow.uturn.forward", help: L10n.text("Повторить")),
]

/// Кнопка инструмента: иконка или короткая подпись, подсветка активного форматирования.
struct ToolButton: View {
    @EnvironmentObject private var state: AppState
    let tool: Tool
    var onPick: () -> Void = {}
    var compact = false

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
        .inspectorButtonStyle(compact: compact, highlighted: state.activeMarks.contains(tool.id))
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
        .disabled(state.mode == .read || !state.canUseDocument || state.isPlainText)
    }
}

struct TocList: View {
    @EnvironmentObject private var state: AppState
    var onPick: () -> Void = {}

    var body: some View {
        if state.toc.isEmpty {
            Text(state.activeTabID == nil ? L10n.text("Нет открытого документа") : L10n.text("В документе нет заголовков"))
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
            .scrollContentBackground(state.appearanceStyle.panelColor == nil ? .automatic : .hidden)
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
            Label(L10n.text("Добавить диаграмму"), systemImage: "plus")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(!state.canUseDocument || state.isPlainText)
        .hoverHint(L10n.text("Выбрать тип диаграммы"))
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
        .accessibilityValue(isCollapsed ? L10n.text("Свёрнуто") : L10n.text("Развёрнуто"))
        .hoverHint(isCollapsed ? L10n.text("Развернуть раздел") : L10n.text("Свернуть раздел"))
    }
}

private struct CompactInspectorControl: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    static let height: CGFloat = 28
    var isPressed = false
    var highlighted = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        return content
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(highlighted ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background(highlighted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(isPressed ? 0.13 : 0.06),
                        in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.13), lineWidth: 1) }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(shape)
    }
}

private struct CompactInspectorButtonStyle: ButtonStyle {
    var highlighted: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(CompactInspectorControl(isPressed: configuration.isPressed, highlighted: highlighted))
    }
}

extension View {
    @ViewBuilder
    func inspectorButtonStyle(compact: Bool, highlighted: Bool = false) -> some View {
        if compact {
            buttonStyle(CompactInspectorButtonStyle(highlighted: highlighted))
        } else {
            buttonStyle(.bordered).tint(highlighted ? Color.accentColor : nil)
        }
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
            compactButton(L10n.text("Свернуть инструменты"), symbol: "arrow.down.right.and.arrow.up.left") {
                state.compactToolsCollapsed = true
            }
            Divider()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(tools) { ToolButton(tool: $0, compact: true) }
                        .disabled(state.mode == .read || !state.canUseDocument || state.isPlainText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }
        }
    }

    private var toolsButton: some View {
        compactButton(L10n.text("Инструменты"), symbol: "wrench.and.screwdriver") {
            showToolsPopover.toggle()
        }
        .popover(isPresented: $showToolsPopover, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.text("Инструменты")).font(.headline)
                    Spacer()
                    Button {
                        showToolsPopover = false
                        state.compactToolsCollapsed = false
                    } label: {
                        Label(L10n.text("Развернуть"), systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .hoverHint(L10n.text("Развернуть инструменты в панели"))
                }
                InspectorToolGrid { showToolsPopover = false }
                    .environmentObject(state)
            }
            .padding(12)
            .frame(width: 264)
        }
    }

    private var contentsButton: some View {
        compactButton(L10n.text("Содержание"), symbol: "list.bullet.indent") {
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
            Label(L10n.text("Добавить диаграмму"), systemImage: "point.3.connected.trianglepath.dotted")
                .labelStyle(.iconOnly)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .modifier(CompactInspectorControl())
        .disabled(!state.canUseDocument || state.isPlainText)
        .hoverHint(L10n.text("Добавить диаграмму"))
        .padding(8)
    }

    private func compactButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
        .inspectorButtonStyle(compact: true)
        .hoverHint(title)
        .padding(8)
    }
}

private struct InspectorFooter: View {
    @EnvironmentObject private var state: AppState
    var compact = false

    var body: some View {
        VStack(spacing: 5) {
            outputButton(L10n.text("Печать"), symbol: "printer", action: .print)
            outputButton(L10n.text("Экспорт PDF"), symbol: "square.and.arrow.up", action: .pdf)
            SettingsButton(compact: compact)
        }
        .padding(compact ? 8 : 10)
    }

    private func outputButton(_ title: String, symbol: String, action: DocumentOutputAction) -> some View {
        Button { state.outputDocument(action) } label: {
            if compact {
                Label(title, systemImage: symbol)
                    .labelStyle(.iconOnly)
            } else {
                Label(title, systemImage: symbol)
                    .frame(maxWidth: .infinity)
            }
        }
        .inspectorButtonStyle(compact: compact)
        .hoverHint("\(title) (\(state.shortcutBinding(for: action.shortcutAction).label))")
        .disabled(!state.canUseDocument || state.isPreparingOutput)
    }
}

/// Полоса вкладок над документом. Нижняя линия выделяет активную вкладку.
struct TabStrip: View {
    @EnvironmentObject private var state: AppState
    static let height: CGFloat = 28
    private let newTabButtonID = "newTabButton"
    private let newTabButtonWidth: CGFloat = 32

    private var backgroundColor: Color {
        state.appearanceStyle.panelColor ?? Color(nsColor: .controlBackgroundColor)
    }

    private struct NewTabButtonBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }

        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = nextValue() ?? value
        }
    }

    private var newTabButton: some View {
        Button { state.newTab() } label: {
            Label(L10n.text("Новая вкладка"), systemImage: "plus")
                .labelStyle(.iconOnly)
                .frame(width: newTabButtonWidth, height: Self.height)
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
                        .frame(width: newTabButtonWidth, height: Self.height)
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
                            .background(backgroundColor)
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
        .frame(height: Self.height)
        // Непрозрачный цвет, а не материал: в снимках изнутри приложения материалы рисуются чёрным.
        .background(backgroundColor)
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

    private var tagMatches: [DocumentTagMatch] {
        guard let file = tab.file else { return [] }
        let matches = state.documentTags.matches(at: file, inheriting: !tab.isNote)
        return matches.filter(\.isDirect) + matches.filter { !$0.isDirect }
    }

    var body: some View {
        let matches = tagMatches
        HStack(spacing: 8) {
            if tab.isNote {
                Image(systemName: "note.text").foregroundStyle(.secondary)
            }
            Text(tab.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: active ? 250 : 185, alignment: .leading)
                .help(tab.file?.path ?? (tab.isDemo ? L10n.text("демо-документ") : tab.title))
                .foregroundStyle(active ? .primary : .secondary)
                .fontWeight(active ? .semibold : .regular)
                .accessibilityAddTraits(active ? .isSelected : [])
                .draggable(TabDragPayload(id: tab.id))
            if active {
                TabTagIndicator(matches: matches, isNote: tab.isNote)
                    .id(tab.id)
            }
            if tab.isDirty {
                Circle()
                    .fill(.orange)
                    .frame(width: 6, height: 6)
                    .help(L10n.text("Есть несохранённые изменения"))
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
        .frame(height: TabStrip.height)
        .background(isDropTargeted ? Color.accentColor.opacity(0.13) : .clear)
        .overlay(alignment: .leading) {
            TabTagStripe(matches: matches)
        }
        .overlay(alignment: .bottom) {
            if active {
                Capsule()
                    .fill(Color.primary.opacity(0.65))
                    .frame(height: 2)
                    .padding(.horizontal, 6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 0.5)
                .allowsHitTesting(false)
        }
        .overlay {
            if isDropTargeted {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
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
                Button(L10n.text("Теги…")) { state.tagTarget = DocumentTagTarget(url: file, kind: tab.isNote ? .note : .file) }
                if !tab.isNote, state.sidebarBranch(to: file) != nil {
                    Button(L10n.text("Показать в дереве")) { state.revealTabInSidebar(tab) }
                }
            }
            Button(L10n.text("Закрыть")) { state.closeTab(tab.id) }
            Button(L10n.text("Закрыть остальные")) { state.closeOtherTabs(tab.id) }
        }
    }
}
