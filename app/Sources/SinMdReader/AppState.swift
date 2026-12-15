import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Тема: как в системе (по умолчанию) или выбранная вручную — для окна и документа сразу.
enum ThemeChoice: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L10n.text("Как в системе")
        case .light: return L10n.text("Светлая")
        case .dark: return L10n.text("Тёмная")
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum AppearanceStyle: String, Identifiable {
    case white, paper, graphite, night, fallout, dracula
    case githubLight = "github-light"
    case blulocoDark = "bluloco-dark"

    static let lightStyles: [Self] = [.white, .paper, .githubLight]
    static let darkStyles: [Self] = [.graphite, .night, .fallout, .dracula, .blulocoDark]
    static let lightKey = "lightAppearanceStyle"
    static let darkKey = "darkAppearanceStyle"

    var id: String { rawValue }
    var isDark: Bool { Self.darkStyles.contains(self) }

    var title: String {
        switch self {
        case .white: "Mac Light"
        case .paper: L10n.text("Бумага")
        case .githubLight: "GitHub Light"
        case .graphite: "Mac Dark"
        case .night: L10n.text("Ночь")
        case .fallout: "Fallout"
        case .dracula: "Dracula"
        case .blulocoDark: "Bluloco Dark"
        }
    }

    static func saved(forKey key: String, default defaultStyle: Self) -> Self {
        guard let value = UserDefaults.standard.string(forKey: key), let style = Self(rawValue: value),
              style.isDark == defaultStyle.isDark else { return defaultStyle }
        return style
    }
}

/// Правая панель: инструменты и содержание целиком, только иконки или ничего.
enum PanelState: String, CaseIterable, Identifiable {
    case open, compact, closed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: return L10n.text("Открыта")
        case .compact: return L10n.text("Компактная")
        case .closed: return L10n.text("Скрыта")
        }
    }

    var symbol: String {
        switch self {
        case .open: return "sidebar.trailing"
        case .compact: return "sidebar.squares.trailing"
        case .closed: return "rectangle"
        }
    }

    var next: PanelState {
        switch self {
        case .open: return .compact
        case .compact: return .closed
        case .closed: return .open
        }
    }
}

enum InspectorSection: String, CaseIterable, Identifiable {
    case tools, contents, diagrams

    static let orderKey = "inspectorOrder"
    static let collapsedKey = "collapsedInspectorSections"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .tools: return L10n.text("Инструменты")
        case .contents: return L10n.text("Содержание")
        case .diagrams: return L10n.text("Диаграммы")
        }
    }

    static func savedOrder(in defaults: UserDefaults) -> [Self] {
        if let values = defaults.stringArray(forKey: orderKey) {
            let sections = values.compactMap(Self.init(rawValue:))
            if sections.count == allCases.count, Set(sections) == Set(allCases) { return sections }
        }
        if defaults.string(forKey: orderKey) == "contentsFirst" { return [.contents, .tools, .diagrams] }
        return allCases
    }
}

/// Открытый документ. Вкладки хранят текст в памяти, поэтому переключение между ними
/// не теряет несохранённые правки; редактор (один веб-вид) показывает активную вкладку.
struct DocumentTab: Identifiable {
    let id: UUID
    var file: URL?
    var markdown: String
    var savedMarkdown: String
    var startedBlank = false
    var isNote = false
    var isLoading = false

    var isPlainText: Bool { file?.pathExtension.lowercased() == "txt" }
    var isDemo: Bool { file == nil && !startedBlank }
    var isUntitled: Bool { file == nil && startedBlank }
    var isDirty: Bool { !isDemo && markdown != savedMarkdown }
    var title: String {
        if let file { return isNote ? Note(id: file).title : file.lastPathComponent }
        return isUntitled ? L10n.text("Без названия") : L10n.text("Добро пожаловать")
    }
}

@MainActor
final class AppState: ObservableObject {
    enum SidebarReveal: Equatable {
        case file(URL)
        case note(URL)
    }

    static let shared = AppState()
    private static let demoDismissedKey = "demoDocumentDismissed"
    private static let fontSizeKey = "documentFontSize"
    private static let documentWidthKey = "documentWidth"
    static let defaultDocumentFontSize = 16
    static let documentFontSizes = 10...32
    private static let documentWidths = 360...2000

    @Published private(set) var projects: [Project] = []
    @Published private(set) var notesTree: FileNode?
    let notesStore: NotesStore
    @Published private(set) var archivedFolders: [URL] = []
    @Published private var folderExpansion: [String: Bool] = [:]
    private let sidebarDefaults: UserDefaults?
    private static let sidebarKey = "sidebarFolders"
    private static let noteOrderKey = "noteOrder"
    private var noteOrder: [String] = [] {
        didSet { sidebarDefaults?.set(noteOrder, forKey: Self.noteOrderKey) }
    }
    private static let documentTagsKey = "documentTags"
    @Published private(set) var documentTags = DocumentTags()
    @Published var tagTarget: DocumentTagTarget?
    @Published var selected: URL?
    @Published var sidebarReveal: SidebarReveal?
    @Published var tabs: [DocumentTab] = []
    @Published var activeTabID: DocumentTab.ID? {
        didSet { if activeTabID != oldValue && hoveredLinkAddress != nil { hoveredLinkAddress = nil } }
    }
    @Published var mode: EditorMode = .read
    @Published private(set) var hoveredLinkAddress: String?
    @Published private(set) var documentFontSize = AppState.defaultDocumentFontSize
    private(set) var documentWidth = 820
    @Published var toc: [TocItem] = []
    @Published private(set) var isDocumentFindVisible = false
    @Published private(set) var documentFindFocus = 0
    @Published var documentFindQuery = "" {
        didSet { if documentFindQuery != oldValue { refreshDocumentFind() } }
    }
    @Published private(set) var documentFindResult: DocumentFindResult?
    @Published var diagramDraft: DiagramDraft?
    @Published private(set) var isPreparingOutput = false
    @Published private(set) var shortcutOverrides: [String: ShortcutBinding] = [:]
    @Published var activeMarks: Set<String> = []
    /// Содержание во всплывающем окне компактной панели.
    @Published var showTocPopover = false
    private var lastVisiblePanel: PanelState = .open
    @Published var panel = PanelState(rawValue: UserDefaults.standard.string(forKey: "rightPanel") ?? "") ?? .open {
        didSet {
            guard panel != oldValue else { return }
            if panel == .closed { lastVisiblePanel = oldValue }
            UserDefaults.standard.set(panel.rawValue, forKey: "rightPanel")
        }
    }
    // AppKit ещё использует содержимое и ширину колонки во время её скрытия.
    var inspectorLayout: PanelState { panel == .closed ? lastVisiblePanel : panel }

    @Published private(set) var inspectorOrder = InspectorSection.savedOrder(in: .standard) {
        didSet { UserDefaults.standard.set(inspectorOrder.map(\.rawValue), forKey: InspectorSection.orderKey) }
    }
    @Published private(set) var collapsedInspectorSections = Set(
        (UserDefaults.standard.stringArray(forKey: InspectorSection.collapsedKey) ?? [])
            .compactMap(InspectorSection.init(rawValue:))
    ) {
        didSet {
            UserDefaults.standard.set(collapsedInspectorSections.map(\.rawValue), forKey: InspectorSection.collapsedKey)
        }
    }
    @Published var compactToolsCollapsed = UserDefaults.standard.bool(forKey: "compactToolsCollapsed") {
        didSet { UserDefaults.standard.set(compactToolsCollapsed, forKey: "compactToolsCollapsed") }
    }
    /// Итоговая тема окна и документа; меняется только через `theme` и системное оформление.
    @Published private(set) var dark = false
    @Published var theme = ThemeChoice(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
        didSet {
            guard theme != oldValue else { return }
            UserDefaults.standard.set(theme.rawValue, forKey: "theme")
            applyTheme()
        }
    }
    @Published var lightStyle = AppearanceStyle.saved(forKey: AppearanceStyle.lightKey, default: .white) {
        didSet {
            UserDefaults.standard.set(lightStyle.rawValue, forKey: AppearanceStyle.lightKey)
            syncStyle()
        }
    }
    @Published var darkStyle = AppearanceStyle.saved(forKey: AppearanceStyle.darkKey, default: .graphite) {
        didSet {
            UserDefaults.standard.set(darkStyle.rawValue, forKey: AppearanceStyle.darkKey)
            syncStyle()
        }
    }
    var appearanceStyle: AppearanceStyle { dark ? darkStyle : lightStyle }
    private var appearanceObservation: NSKeyValueObservation?
    @Published var message: String?

    let editor: WebEditor
    /// Открывает главное окно, если его закрыли; задаётся окном при появлении.
    var reopenWindow: (() -> Void)?
    /// Открывает окно настроек (системное действие SwiftUI); задаётся окном при появлении.
    var openSettingsAction: (() -> Void)?

    @Published var settingsTab: SettingsTab = .general

    func showSettings() { openSettingsAction?() }

    func showShortcutSettings() {
        settingsTab = .shortcuts
        showSettings()
    }

    func shortcutBinding(for action: ShortcutAction) -> ShortcutBinding {
        shortcutOverrides[action.rawValue] ?? action.defaultBinding
    }

    func shortcutHint(for action: ShortcutAction) -> String {
        "\(action.title) (\(shortcutBinding(for: action).label))"
    }

    func assignShortcut(_ binding: ShortcutBinding, to action: ShortcutAction) -> String? {
        guard binding != shortcutBinding(for: action) else { return nil }
        if let conflict = ShortcutAction.allCases.first(where: { $0 != action && shortcutBinding(for: $0) == binding }) {
            return conflict.title
        }
        if let title = binding.conflictingMenuTitle(in: NSApp.mainMenu) { return title }
        shortcutOverrides[action.rawValue] = binding == action.defaultBinding ? nil : binding
        binding.apply(toTitle: action.title, in: NSApp.mainMenu)
        saveShortcuts()
        return nil
    }

    func resetShortcuts() {
        let changed = ShortcutAction.allCases.filter { shortcutOverrides[$0.rawValue] != nil }
        shortcutOverrides.removeAll()
        for action in changed { action.defaultBinding.apply(toTitle: action.title, in: NSApp.mainMenu) }
        saveShortcuts()
    }

    private func saveShortcuts() {
        guard ProcessInfo.processInfo.environment["SINMD_SELFCHECK"] != "1" else { return }
        if let data = try? JSONEncoder().encode(shortcutOverrides) {
            UserDefaults.standard.set(data, forKey: ShortcutBinding.defaultsKey)
        }
    }

    func moveInspectorSection(_ section: InspectorSection, by offset: Int) {
        guard let index = inspectorOrder.firstIndex(of: section),
              inspectorOrder.indices.contains(index + offset) else { return }
        inspectorOrder.swapAt(index, index + offset)
    }

    func toggleInspectorSection(_ section: InspectorSection) {
        guard section != .tools else { return }
        if collapsedInspectorSections.contains(section) {
            collapsedInspectorSections.remove(section)
        } else {
            collapsedInspectorSections.insert(section)
        }
    }

    private var activeIndex: Int? { tabs.firstIndex { $0.id == activeTabID } }
    var activeTab: DocumentTab? { activeIndex.map { tabs[$0] } }

    /// Доступ к документу активной вкладки в прежних терминах — для видов и самопроверки.
    var currentFile: URL? { activeTab?.file }
    var markdown: String {
        get { activeTab?.markdown ?? "" }
        set { if let i = activeIndex { tabs[i].markdown = newValue } }
    }
    var savedMarkdown: String {
        get { activeTab?.savedMarkdown ?? "" }
        set { if let i = activeIndex { tabs[i].savedMarkdown = newValue } }
    }

    var isDirty: Bool { activeTab?.isDirty ?? false }
    var canUseDocument: Bool { activeTab?.isLoading == false }
    var isPlainText: Bool { activeTab?.isPlainText == true }
    var canSave: Bool { canUseDocument && (isDirty || activeTab?.isUntitled == true) }
    var title: String { activeTab?.title ?? "SinMdReader" }

    var subtitle: String {
        guard let tab = activeTab else { return "" }
        guard let file = tab.file else { return tab.isUntitled ? L10n.text("Новый документ") : L10n.text("демо-документ") }
        if tab.isNote { return isDirty ? L10n.text("Заметка • не сохранена") : L10n.text("Заметка") }
        let parent = file.deletingLastPathComponent().standardizedFileURL
        let folder = projects.first { Files.contains(parent, in: $0.id) }
        let shown = folder.flatMap { $0.id.path == "/" ? nil : $0 }.map {
            parent.pathComponents.dropFirst($0.id.pathComponents.count - 1).joined(separator: "/")
        }
        return (shown ?? parent.path) + (isDirty ? L10n.text(" • не сохранено") : "")
    }

    var words: Int {
        markdown.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count
    }

    private init() {
        editor = WebEditor()
        let isSelfCheck = ProcessInfo.processInfo.environment["SINMD_SELFCHECK"] == "1"
        let notesDirectory = isSelfCheck
            ? FileManager.default.temporaryDirectory.appendingPathComponent("sinmd-notes-\(UUID().uuidString)", isDirectory: true)
            : URL.applicationSupportDirectory.appendingPathComponent("SinMdReader", isDirectory: true)
                .appendingPathComponent("Notes", isDirectory: true)
        notesStore = NotesStore(directory: notesDirectory)
        sidebarDefaults = isSelfCheck ? nil : .standard
        noteOrder = sidebarDefaults?.stringArray(forKey: Self.noteOrderKey) ?? []
        if !isSelfCheck, let data = UserDefaults.standard.data(forKey: ShortcutBinding.defaultsKey),
           let saved = try? JSONDecoder().decode([String: ShortcutBinding].self, from: data) {
            shortcutOverrides = saved.filter { ShortcutAction(rawValue: $0.key) != nil && $0.value.isValid }
        }
        if !isSelfCheck, let size = UserDefaults.standard.object(forKey: Self.fontSizeKey) as? Int,
           Self.documentFontSizes.contains(size) {
            documentFontSize = size
        }
        if let width = sidebarDefaults?.object(forKey: Self.documentWidthKey) as? Int,
           Self.documentWidths.contains(width) {
            documentWidth = width
        }
        if let data = sidebarDefaults?.data(forKey: Self.sidebarKey),
           let folders = try? JSONDecoder().decode(SidebarFolders.self, from: data) {
            projects = folders.projects.map { Files.project(at: $0) }
            archivedFolders = folders.archive
            folderExpansion = folders.expansion
        }
        if let data = sidebarDefaults?.data(forKey: Self.documentTagsKey),
           let tags = try? JSONDecoder().decode(DocumentTags.self, from: data) {
            documentTags = tags
        }
        editor.onChange = { [weak self] id, markdown in self?.updateDocument(id, markdown: markdown) }
        editor.onToc = { [weak self] items in
            guard let self, canUseDocument else { return }
            toc = items
        }
        editor.onMarks = { [weak self] marks in
            guard let self, canUseDocument, !isPlainText else { return }
            activeMarks = marks
        }
        editor.onFindResult = { [weak self] id, query, result in
            guard let self, isDocumentFindVisible, activeTabID == id, documentFindQuery == query else { return }
            documentFindResult = result
        }
        editor.onLink = { [weak self] href, id, inReading in
            self?.followLink(href, from: id, inReading: inReading)
        }
        editor.onLinkHover = { [weak self] href, id, mode in
            self?.updateHoveredLink(href, from: id, mode: mode)
        }
        editor.onDocumentWidthChange = { [weak self] width in
            guard let self, Self.documentWidths.contains(width), documentWidth != width else { return }
            documentWidth = width
            sidebarDefaults?.set(width, forKey: Self.documentWidthKey)
        }
        editor.onMissingFragment = { [weak self] id, fragment in
            guard let self, activeTabID == id else { return }
            message = L10n.text("Раздел «\(fragment)» не найден.")
        }
        applyTheme()
        editor.setDocumentFontSize(documentFontSize)
        editor.setDocumentWidth(documentWidth)
        if isSelfCheck || !UserDefaults.standard.bool(forKey: Self.demoDismissedKey) {
            let demo = Self.demoTab()
            tabs = [demo]
            activate(demo.id)
        } else {
            editor.setMode(mode)
        }
        runSelfCheckIfAsked()
        startUpdates()
    }

    private func startUpdates() {
        let updater = Updater.shared
        updater.confirmQuit = { [weak self] in self?.confirmLeavingCurrent() ?? true }
        Updater.confirmUpdatedLaunch()
        let env = ProcessInfo.processInfo.environment
        if env["SINMD_UPDATE_NOW"] == "1" {
            Task { await updater.installLatestNow() }
        } else if env["SINMD_SELFCHECK"] == nil {
            Task { await updater.checkIfDue() }
        }
    }

    // MARK: Modes and tools

    func setMode(_ newMode: EditorMode) {
        guard !isPlainText else { return }
        if hoveredLinkAddress != nil { hoveredLinkAddress = nil }
        mode = newMode
        editor.setMode(newMode)
    }

    func updateHoveredLink(_ href: String?, from id: DocumentTab.ID, mode: EditorMode) {
        guard let tab = activeTab, tab.id == id, self.mode == mode else { return }
        let address: String? = href.flatMap { $0.isEmpty ? nil : ReadingLink.previewAddress($0, from: tab.file) }
        if hoveredLinkAddress != address { hoveredLinkAddress = address }
    }

    func setDocumentFontSize(_ size: Int) {
        let limits = Self.documentFontSizes
        let bounded = min(max(limits.lowerBound, size), limits.upperBound)
        guard bounded != documentFontSize else { return }
        documentFontSize = bounded
        if ProcessInfo.processInfo.environment["SINMD_SELFCHECK"] != "1" {
            UserDefaults.standard.set(bounded, forKey: Self.fontSizeKey)
        }
        editor.setDocumentFontSize(bounded)
    }

    func run(_ command: String) {
        guard canUseDocument, !isPlainText else { return }
        if command == "diagram" {
            startDiagram(.mermaid)
            return
        }
        if command == "link" {
            if let href = ask(title: L10n.text("Адрес ссылки"), value: "https://") { editor.setLink(href) }
            return
        }
        editor.run(command: command)
    }

    func goto(_ item: TocItem) {
        editor.goto(heading: item.id)
    }

    func followLink(_ href: String, from id: DocumentTab.ID, inReading: Bool) {
        guard let tab = activeTab, tab.id == id else { return }
        if !inReading {
            if let url = URL(string: href), let external = ReadingLink.externalURL(url) {
                NSWorkspace.shared.open(external)
            }
            return
        }
        guard mode == .read else { return }

        do {
            switch try ReadingLink.resolve(href, from: tab.file) {
            case .external(let url):
                if !NSWorkspace.shared.open(url) { message = L10n.text("Не удалось открыть ссылку.") }
            case .fragment(let fragment):
                editor.goto(fragment: fragment, documentID: id)
            case .document(let url, let fragment):
                if let targetID = open(url) {
                    editor.goto(fragment: fragment ?? "", documentID: targetID)
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func showDocumentFind() {
        guard canUseDocument else { return }
        isDocumentFindVisible = true
        documentFindFocus &+= 1
        refreshDocumentFind()
    }

    func closeDocumentFind(restoreFocus: Bool = true) {
        guard isDocumentFindVisible else { return }
        isDocumentFindVisible = false
        documentFindResult = nil
        if let activeTabID { editor.setFindQuery("", documentID: activeTabID) }
        if restoreFocus { editor.focusDocument() }
    }

    func moveDocumentFind(by offset: Int) {
        guard isDocumentFindVisible, let activeTabID, (documentFindResult?.total ?? 0) > 0 else { return }
        editor.moveFind(by: offset, documentID: activeTabID)
    }

    private func refreshDocumentFind() {
        guard isDocumentFindVisible, let activeTabID else { return }
        documentFindResult = nil
        if canUseDocument { editor.setFindQuery(documentFindQuery, documentID: activeTabID) }
    }

    func startDiagram(_ type: DiagramSyntax) {
        guard canUseDocument, !isPlainText, let activeTabID else { return }
        diagramDraft = DiagramDraft(syntax: type, documentID: activeTabID)
    }

    func insertDiagram(_ code: String, draft: DiagramDraft) {
        guard let tab = tabs.first(where: { $0.id == draft.documentID }) else {
            message = L10n.text("Вкладка, для которой создана диаграмма, уже закрыта.")
            return
        }
        guard !tab.isPlainText, !tab.isLoading else { return }
        if tab.isDemo {
            newTab()
        } else {
            activate(tab.id)
            if mode == .read { setMode(.wysiwyg) }
        }
        if let activeTabID {
            editor.insertDiagram(code, syntax: draft.syntax.rawValue, documentID: activeTabID)
        }
    }

    func outputDocument(_ action: DocumentOutputAction) {
        guard !isPreparingOutput, let tab = activeTab, !tab.isLoading, let window = editor.webView.window else { return }
        isPreparingOutput = true
        let title = tab.file?.deletingPathExtension().lastPathComponent ?? tab.title

        Task {
            defer { isPreparingOutput = false }
            do {
                let html = try await editor.printableHTML(documentID: tab.id, title: title)
                guard window.isVisible else { return }

                let destination: URL?
                switch action {
                case .print:
                    destination = nil
                case .pdf:
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.pdf]
                    panel.nameFieldStringValue = title + ".pdf"
                    panel.directoryURL = tab.file?.deletingLastPathComponent() ?? projects.last?.id
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    destination = url
                }

                let output = DocumentOutput(resourceRoot: Res.web)
                try await output.load(html)
                guard window.isVisible else { return }
                if let destination {
                    try await output.exportPDF(to: destination)
                    message = L10n.text("PDF сохранён")
                } else {
                    await output.printDocument(title: title, from: window)
                }
            } catch {
                message = "\(action.errorTitle): \(error.localizedDescription)"
            }
        }
    }

    /// Кнопка темы: переключает на противоположную видимой и запоминает выбор.
    func toggleTheme() {
        switch theme {
        case .light: theme = .dark
        case .dark: theme = .light
        case .system:
            let systemDark = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            theme = systemDark ? .light : .dark
        }
    }

    /// Явную тему передаём редактору сразу, системную читаем из AppKit.
    func applyTheme() {
        guard let app = NSApp else { return }
        let appearance = theme.appearance
        app.appearance = appearance
        syncDark(with: appearance ?? app.effectiveAppearance)
        if appearanceObservation == nil {
            appearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, self.theme == .system, let app = NSApp else { return }
                    self.syncDark(with: app.effectiveAppearance)
                }
            }
        }
    }

    private func syncDark(with appearance: NSAppearance) {
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if isDark != dark { dark = isDark }
        syncStyle()
    }

    private var sentStyle: AppearanceStyle?

    private func syncStyle() {
        let style = appearanceStyle
        guard style != sentStyle else { return }
        sentStyle = style
        editor.setTheme(style)
    }

    // MARK: Files

    func refreshNotes() {
        do {
            notesTree = try notesStore.tree(order: noteOrder)
        } catch {
            message = L10n.text("Не удалось загрузить заметки: \(error.localizedDescription)")
        }
    }

    func newNote(in folder: URL? = nil) {
        do {
            let note = try notesStore.create(in: folder)
            showNoteFolder(note.id.deletingLastPathComponent())
            if open(note.id) != nil {
                setMode(mode == .read ? .wysiwyg : mode)
                sidebarReveal = .note(note.id)
            }
        } catch {
            message = L10n.text("Не удалось создать заметку: \(error.localizedDescription)")
        }
    }

    @discardableResult
    func newNotesFolder(in parent: URL? = nil) -> Bool {
        guard let name = askFolderName(title: L10n.text("Новая папка заметок"), value: L10n.text("Новая папка")) else { return false }
        do {
            let folder = try notesStore.createFolder(name, in: parent)
            showNoteFolder(folder.deletingLastPathComponent())
            return true
        } catch {
            message = L10n.text("Не удалось создать папку заметок: \(error.localizedDescription)")
            return false
        }
    }

    func renameNotesFolder(_ folder: URL) {
        guard let name = askFolderName(title: L10n.text("Переименовать папку заметок"), value: folder.lastPathComponent) else { return }
        do {
            try renameNotesFolder(folder, to: name)
        } catch {
            message = L10n.text("Не удалось переименовать папку заметок: \(error.localizedDescription)")
        }
    }

    func renameNotesFolder(_ folder: URL, to name: String) throws {
        let tagSource = DocumentTags.path(for: folder)
        let destination = try notesStore.renameFolder(folder, to: name)
        relocateNoteItems(from: folder, tagSource: tagSource, to: destination, isFolder: true)
    }

    @discardableResult
    func moveNote(_ note: Note, to folder: URL) -> Bool {
        guard note.id.deletingLastPathComponent().path != folder.path else { return false }
        do {
            try moveNote(note, into: folder)
            return true
        } catch {
            message = L10n.text("Не удалось переместить заметку: \(error.localizedDescription)")
            return false
        }
    }

    func moveNote(_ note: Note, into folder: URL) throws {
        let tagSource = DocumentTags.path(for: note.id)
        let moved = try notesStore.move(note, into: folder)
        relocateNoteItems(from: note.id, tagSource: tagSource, to: moved.id)
    }

    @discardableResult
    func placeNote(_ source: URL, nextTo target: URL, after: Bool) -> Bool {
        guard let tree = notesTree,
              let sourceBranch = tree.fileBranch(to: source), let sourceFile = sourceBranch.last,
              let targetBranch = tree.fileBranch(to: target), let targetFile = targetBranch.last,
              let folder = targetBranch.dropLast().last, sourceFile != targetFile else { return false }
        let siblings = tree.folders.first { $0.id == folder }?.children ?? []
        let currentOrder = siblings.filter { !$0.isDirectory }.map(\.id.path)
        let sameFolder = sourceBranch.dropLast().last == folder
        let destination = sameFolder ? sourceFile : folder.appendingPathComponent(sourceFile.lastPathComponent, isDirectory: false)
        var reordered = currentOrder.filter { $0 != sourceFile.path }
        guard let index = reordered.firstIndex(of: targetFile.path) else { return false }
        reordered.insert(destination.path, at: after ? index + 1 : index)
        if sameFolder {
            guard reordered != currentOrder else { return false }
        } else {
            guard moveNote(Note(id: sourceFile), to: folder) else { return false }
        }
        let reorderedPaths = Set(reordered)
        noteOrder = noteOrder.filter { !reorderedPaths.contains($0) } + reordered
        refreshNotes()
        return true
    }

    private func showNoteFolder(_ folder: URL) {
        expandNoteFolder(folder)
        refreshNotes()
        saveSidebar()
    }

    private func expandNoteFolder(_ folder: URL) {
        var ancestor = folder
        let root = notesStore.root
        while ancestor.path != root.path && Files.contains(ancestor, in: root) {
            folderExpansion[ancestor.path] = true
            ancestor = ancestor.deletingLastPathComponent()
        }
    }

    func renameNote(_ note: Note) {
        guard let title = ask(title: L10n.text("Переименовать заметку"), value: note.title) else { return }
        do {
            try renameNote(note, to: title)
        } catch {
            message = L10n.text("Не удалось переименовать заметку: \(error.localizedDescription)")
        }
    }

    func renameNote(_ note: Note, to title: String) throws {
        let tagSource = DocumentTags.path(for: note.id)
        let renamed = try notesStore.rename(note, to: title)
        relocateNoteItems(from: note.id, tagSource: tagSource, to: renamed.id)
    }

    private func relocateNoteItems(from source: URL, tagSource: String, to destination: URL, isFolder: Bool = false) {
        let tagDestination = DocumentTags.path(for: destination)
        guard tagSource != tagDestination else { return }
        updateDocumentTags { $0.relocate(from: tagSource, to: tagDestination) }
        if isFolder || source.deletingLastPathComponent().path == destination.deletingLastPathComponent().path {
            noteOrder = noteOrder.map {
                Files.relocating(URL(fileURLWithPath: $0, isDirectory: false), from: source, to: destination).path
            }
        } else {
            noteOrder.removeAll { $0 == source.path }
        }
        if isFolder { relocateFolderExpansion(from: source, to: destination) }
        relocateOpenFiles(from: source, to: destination)
        showNoteFolder(destination.deletingLastPathComponent())
    }

    func trashNote(_ note: Note) {
        let alert = NSAlert()
        alert.messageText = L10n.text("Переместить заметку «\(note.title)» в Корзину?")
        alert.addButton(withTitle: L10n.text("Отмена")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L10n.text("В Корзину")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        do {
            try FileManager.default.trashItem(at: note.id, resultingItemURL: nil)
            noteOrder.removeAll { $0 == note.id.path }
            updateDocumentTags { $0.removeAssignments(at: note.id) }
            let previousIndex = activeIndex ?? 0
            tabs.removeAll { $0.file == note.id }
            if activeTab == nil { selectTabAfterClosing(at: previousIndex) }
            if selected == note.id { selected = nil }
            refreshNotes()
        } catch {
            message = L10n.text("Не удалось переместить заметку в Корзину: \(error.localizedDescription)")
        }
    }

    private func updateDocument(_ id: DocumentTab.ID, markdown: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        var tab = tabs[index]
        guard tab.markdown != markdown || (tab.isNote && tab.isDirty) else { return }
        tab.markdown = markdown
        if tab.isNote, tab.isDirty, let file = tab.file {
            do {
                try markdown.write(to: file, atomically: true, encoding: .utf8)
                tab.savedMarkdown = markdown
            } catch {
                message = L10n.text("Не удалось сохранить заметку: \(error.localizedDescription)")
            }
        }
        tabs[index] = tab
    }

    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.text("Добавить")
        panel.message = L10n.text("Выберите папки для левой панели")
        guard panel.runModal() == .OK else { return }
        addFolders(panel.urls)
    }

    func addFolders(_ urls: [URL], openFirst: Bool = true) {
        var firstDocument: (folder: URL, file: URL)?
        for url in urls {
            let folder = url.standardizedFileURL
            archivedFolders.removeAll { $0.path == folder.path }
            let project = Files.project(at: folder)
            if let index = projects.firstIndex(where: { $0.id.path == folder.path }) {
                projects[index] = project
            } else {
                projects.append(project)
            }
            if openFirst, firstDocument == nil, let file = Files.firstFile(in: project.root) {
                firstDocument = (folder, file)
            }
        }
        if let firstDocument {
            var ancestor = firstDocument.file.deletingLastPathComponent()
            while Files.contains(ancestor, in: firstDocument.folder) {
                folderExpansion[ancestor.path] = true
                if ancestor.path == firstDocument.folder.path { break }
                ancestor = ancestor.deletingLastPathComponent()
            }
            open(firstDocument.file)
        }
        saveSidebar()
    }

    func isFolderExpanded(_ folder: URL, byDefault defaultValue: Bool) -> Bool {
        folderExpansion[folder.path] ?? defaultValue
    }

    func setFolderExpanded(_ folder: URL, _ expanded: Bool) {
        folderExpansion[folder.path] = expanded
        saveSidebar()
    }

    func sidebarBranch(to file: URL) -> [URL]? {
        projects.lazy.compactMap { $0.root.fileBranch(to: file) }.first
    }

    func revealTabInSidebar(_ tab: DocumentTab) {
        guard let file = tab.file, let branch = sidebarBranch(to: file), let row = branch.last else { return }
        for folder in branch.dropLast() { folderExpansion[folder.path] = true }
        saveSidebar()
        activate(tab.id)
        selected = row
        sidebarReveal = .file(row)
    }

    func archiveFolder(_ folder: URL) {
        guard let index = projects.firstIndex(where: { $0.id.path == folder.path }) else { return }
        archivedFolders.append(projects.remove(at: index).id)
        saveSidebar()
    }

    func removeFolderFromSidebar(_ folder: URL) {
        projects.removeAll { $0.id.path == folder.path }
        archivedFolders.removeAll { $0.path == folder.path }
        saveSidebar()
    }

    private func saveSidebar() {
        let folders = SidebarFolders(projects: projects.map(\.id), archive: archivedFolders, expansion: folderExpansion)
        if let data = try? JSONEncoder().encode(folders) { sidebarDefaults?.set(data, forKey: Self.sidebarKey) }
    }

    func updateDocumentTags(_ update: (inout DocumentTags) -> Void) {
        update(&documentTags)
        if let data = try? JSONEncoder().encode(documentTags) {
            sidebarDefaults?.set(data, forKey: Self.documentTagsKey)
        }
    }

    func newSubfolder(in folder: URL) {
        guard let name = askFolderName(title: L10n.text("Новая подпапка"), value: L10n.text("Новая папка")) else { return }
        do {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name, isDirectory: true),
                                                    withIntermediateDirectories: false)
            setFolderExpanded(folder, true)
            refresh()
        } catch {
            message = L10n.text("Не удалось создать папку: \(error.localizedDescription)")
        }
    }

    func renameFolder(_ folder: URL) {
        guard let name = askFolderName(title: L10n.text("Переименовать папку"), value: folder.lastPathComponent) else { return }
        do {
            try renameFolder(folder, to: name)
        } catch {
            message = L10n.text("Не удалось переименовать папку: \(error.localizedDescription)")
        }
    }

    func renameFolder(_ folder: URL, to name: String) throws {
        guard Files.isVisibleFolderName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        guard name != folder.lastPathComponent else { return }
        let destination = folder.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        let tagSource = DocumentTags.path(for: folder)
        try FileManager.default.moveItem(at: folder, to: destination)
        updateDocumentTags { $0.relocate(from: tagSource, to: DocumentTags.path(for: destination)) }

        func relocated(_ url: URL) -> URL { Files.relocating(url, from: folder, to: destination) }
        projects = projects.map { Files.project(at: relocated($0.id)) }
        archivedFolders = archivedFolders.map(relocated)
        relocateFolderExpansion(from: folder, to: destination)
        relocateOpenFiles(from: folder, to: destination)
        if notesStore.containsFolder(destination) { refreshNotes() }
        saveSidebar()
    }

    private func relocateFolderExpansion(from folder: URL, to destination: URL) {
        let expansion = folderExpansion
        folderExpansion = expansion.filter { !Files.contains(URL(fileURLWithPath: $0.key), in: folder) }
        for (path, expanded) in expansion {
            let newPath = Files.relocating(URL(fileURLWithPath: path, isDirectory: true),
                                           from: folder, to: destination).path
            if newPath != path { folderExpansion[newPath] = expanded }
        }
    }

    private func relocateOpenFiles(from source: URL, to destination: URL) {
        func relocated(_ url: URL) -> URL { Files.relocating(url, from: source, to: destination) }
        for index in tabs.indices {
            tabs[index].file = tabs[index].file.map(relocated)
        }
        selected = selected.map(relocated)
    }

    func renameFile(_ file: URL) {
        guard let name = askFolderName(title: L10n.text("Переименовать файл"), value: file.deletingPathExtension().lastPathComponent)
        else { return }
        do {
            try renameFile(file, to: name)
        } catch {
            message = L10n.text("Не удалось переименовать файл: \(error.localizedDescription)")
        }
    }

    func renameFile(_ file: URL, to name: String) throws {
        guard Files.isVisibleFolderName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        guard name != file.deletingPathExtension().lastPathComponent else { return }
        let destination = file.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
            .appendingPathExtension(file.pathExtension)
        let tagSource = DocumentTags.path(for: file)
        try FileManager.default.moveItem(at: file, to: destination)
        updateDocumentTags { $0.relocate(from: tagSource, to: DocumentTags.path(for: destination)) }
        for index in tabs.indices where tabs[index].file.map(DocumentTags.path(for:)) == tagSource {
            tabs[index].file = destination
        }
        if selected.map(DocumentTags.path(for:)) == tagSource { selected = destination }
        refresh()
    }

    func trashFolder(_ folder: URL) {
        let alert = NSAlert()
        alert.messageText = L10n.text("Переместить «\(folder.lastPathComponent)» в Корзину?")
        alert.informativeText = L10n.text("В Корзину попадёт папка со всем содержимым.")
        alert.addButton(withTitle: L10n.text("Отмена")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L10n.text("В Корзину")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        let isNoteFolder = notesStore.containsFolder(folder)
        let containedTabs = tabs.filter { $0.file.map { Files.contains($0, in: folder) } ?? false }
        for tab in containedTabs {
            guard confirmClosing(tab) else { return }
        }

        do {
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
            projects.removeAll { Files.contains($0.id, in: folder) }
            archivedFolders.removeAll { Files.contains($0, in: folder) }
            folderExpansion = folderExpansion.filter { !Files.contains(URL(fileURLWithPath: $0.key), in: folder) }
            let closed = Set(containedTabs.map(\.id))
            let previousIndex = activeIndex ?? 0
            tabs.removeAll { closed.contains($0.id) }
            if activeTab == nil { selectTabAfterClosing(at: previousIndex) }
            refresh()
            if isNoteFolder {
                noteOrder.removeAll { Files.contains(URL(fileURLWithPath: $0), in: folder) }
                updateDocumentTags { $0.removeAssignments(in: folder) }
                refreshNotes()
            }
            saveSidebar()
        } catch {
            message = L10n.text("Не удалось переместить папку в Корзину: \(error.localizedDescription)")
        }
    }

    func openIfFile(_ url: URL) {
        selected = url
        guard Files.isMarkdown(url) else { return }
        open(url)
    }

    func openFromFinder(_ url: URL) {
        open(url)
        reopenWindow?()
        NSApp.activate(ignoringOtherApps: true)
        if ProcessInfo.processInfo.environment["SINMD_LOG"] == "1" {
            NSLog("open: %@", url.path)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                NSLog("open: окон %d", NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.count)
            }
        }
    }

    static func demoTab() -> DocumentTab {
        DocumentTab(id: UUID(), file: nil, markdown: Demo.document, savedMarkdown: Demo.document)
    }

    func newTab() {
        let tab = DocumentTab(id: UUID(), file: nil, markdown: "", savedMarkdown: "", startedBlank: true)
        tabs.append(tab)
        activate(tab.id)
        setMode(mode == .read ? .wysiwyg : mode)
    }

    @discardableResult
    func open(_ url: URL) -> DocumentTab.ID? {
        // Уже открытый файл не читается с диска заново: в его вкладке могут быть правки.
        if let existing = tabs.first(where: { $0.file?.standardizedFileURL.path == url.standardizedFileURL.path }) {
            selected = existing.file
            if existing.id != activeTabID { activate(existing.id) }
            return existing.id
        }
        if url.pathExtension.lowercased() == "txt" {
            let tab = DocumentTab(id: UUID(), file: url, markdown: "", savedMarkdown: "", isLoading: true)
            tabs.append(tab)
            activate(tab.id)
            readPlainText(at: url, for: tab.id)
            return tab.id
        }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let tab = DocumentTab(id: UUID(), file: url, markdown: text, savedMarkdown: text,
                                  isNote: notesStore.contains(url))
            tabs.append(tab)
            activate(tab.id)
            return tab.id
        } catch {
            message = L10n.text("Не удалось открыть файл: \(error.localizedDescription)")
            return nil
        }
    }

    private func readPlainText(at url: URL, for id: DocumentTab.ID) {
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                let file = url.resolvingSymlinksInPath()
                let values = try file.resourceValues(forKeys: [.isRegularFileKey])
                guard values.isRegularFile == true else { throw CocoaError(.fileReadNoSuchFile) }
                return try String(contentsOf: file, encoding: .utf8)
            }.result
            guard let self, let index = tabs.firstIndex(where: { $0.id == id && $0.isLoading }),
                  let currentURL = tabs[index].file else { return }
            if currentURL != url {
                readPlainText(at: currentURL, for: id)
                return
            }
            switch result {
            case .success(let text):
                var tab = tabs[index]
                tab.markdown = text
                tab.savedMarkdown = text
                tab.isLoading = false
                tabs[index] = tab
                if activeTabID == id { loadEditor(tab) }
            case .failure(let error):
                closeTab(id)
                message = L10n.text("Не удалось открыть файл: \(error.localizedDescription)")
            }
        }
    }

    func activate(_ id: DocumentTab.ID) {
        guard let tab = tabs.first(where: { $0.id == id }), activeTabID != id else { return }
        activeTabID = id
        selected = tab.file
        showTocPopover = false
        if tab.isLoading || tab.isPlainText {
            toc = []
            activeMarks = []
        }
        loadEditor(tab)
    }

    private func loadEditor(_ tab: DocumentTab) {
        if !tab.isLoading {
            editor.load(markdown: tab.markdown, documentID: tab.id, isNote: tab.isNote,
                        isPlainText: tab.isPlainText, mode: mode)
        }
        refreshDocumentFind()
    }

    func closeActiveTab() {
        if let id = activeTabID { closeTab(id) }
    }

    /// Закрывает вкладку; с правками — спрашивает о сохранении.
    func closeTab(_ id: DocumentTab.ID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        guard confirmClosing(tabs[i]) else { return }
        let wasActive = activeTabID == id
        let closedTab = tabs.remove(at: i)
        if closedTab.isDemo, ProcessInfo.processInfo.environment["SINMD_SELFCHECK"] != "1" {
            UserDefaults.standard.set(true, forKey: Self.demoDismissedKey)
        }
        if wasActive { selectTabAfterClosing(at: i) }
    }

    private func selectTabAfterClosing(at index: Int) {
        if !tabs.isEmpty {
            activate(tabs[min(index, tabs.count - 1)].id)
            return
        }
        closeDocumentFind(restoreFocus: false)
        activeTabID = nil
        selected = nil
        toc = []
        activeMarks = []
        showTocPopover = false
    }

    func closeOtherTabs(_ keep: DocumentTab.ID) {
        for tab in tabs where tab.id != keep { closeTab(tab.id) }
    }

    @discardableResult
    func moveTab(_ id: DocumentTab.ID, to targetID: DocumentTab.ID) -> Bool {
        guard id != targetID,
              let source = tabs.firstIndex(where: { $0.id == id }),
              let destination = tabs.firstIndex(where: { $0.id == targetID }) else { return false }
        var reordered = tabs
        let moved = reordered.remove(at: source)
        reordered.insert(moved, at: destination)
        tabs = reordered
        return true
    }

    func selectTab(offset: Int) {
        guard let i = activeIndex, tabs.count > 1 else { return }
        activate(tabs[(i + offset + tabs.count) % tabs.count].id)
    }

    func save() {
        guard canUseDocument else { return }
        guard let url = currentFile else {
            saveAs()
            return
        }
        do {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
            savedMarkdown = markdown
            message = L10n.text("Сохранено")
        } catch {
            message = L10n.text("Ошибка сохранения: \(error.localizedDescription)")
        }
    }

    func saveAs() {
        guard let id = activeTabID, saveAs(tabID: id) else { return }
        message = L10n.text("Сохранено")
    }

    private func saveAs(tabID: DocumentTab.ID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }), !tab.isLoading else { return false }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = tab.file?.lastPathComponent ?? L10n.text("Без названия.md")
        panel.directoryURL = projects.last?.id
        guard panel.runModal() == .OK, var url = panel.url,
              let index = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
        if url.pathExtension.isEmpty {
            url = url.appendingPathExtension(tab.isPlainText ? "txt" : "md")
            guard !FileManager.default.fileExists(atPath: url.path) else {
                message = L10n.text("«\(url.lastPathComponent)» уже существует. Укажите полное имя с расширением.")
                return false
            }
        }
        let destination = url.resolvingSymlinksInPath().path
        guard !tabs.contains(where: { $0.id != tabID && $0.file?.resolvingSymlinksInPath().path == destination }) else {
            message = L10n.text("Этот файл уже открыт в другой вкладке. Выберите другое имя.")
            return false
        }
        do {
            try tabs[index].markdown.write(to: url, atomically: true, encoding: .utf8)
            let destinationIsNote = notesStore.contains(url)
            if !tab.isNote || tab.file?.resolvingSymlinksInPath().path == destination {
                tabs[index].file = url
                tabs[index].savedMarkdown = tabs[index].markdown
                tabs[index].isNote = destinationIsNote
                if activeTabID == tabID {
                    selected = url
                    if tab.isPlainText != tabs[index].isPlainText {
                        loadEditor(tabs[index])
                    } else if tab.isNote != destinationIsNote {
                        editor.setNoteAutosave(destinationIsNote, documentID: tabID)
                    }
                }
            }
            if destinationIsNote { refreshNotes() }
            refresh()
            return true
        } catch {
            message = L10n.text("Ошибка сохранения: \(error.localizedDescription)")
            return false
        }
    }

    func newFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = L10n.text("Без названия.md")
        panel.directoryURL = currentFile?.deletingLastPathComponent() ?? projects.last?.id
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.isEmpty { url = url.appendingPathExtension("md") }
        let name = url.deletingPathExtension().lastPathComponent
        do {
            try "# \(name)\n\n".write(to: url, atomically: true, encoding: .utf8)
            refresh()
            if notesStore.contains(url) { refreshNotes() }
            open(url)
            setMode(.wysiwyg)
        } catch {
            message = L10n.text("Не удалось создать файл: \(error.localizedDescription)")
        }
    }

    func refresh() {
        projects = projects.map { Files.project(at: $0.id) }
    }

    // MARK: Helpers

    /// Перед выходом или обновлением: предлагает сохранить все вкладки с правками.
    func confirmLeavingCurrent() -> Bool {
        for tab in tabs where tab.isDirty {
            if !confirmClosing(tab) { return false }
        }
        return true
    }

    /// Спрашивает о несохранённых правках вкладки; false — пользователь отменил.
    @discardableResult
    private func confirmClosing(_ tab: DocumentTab) -> Bool {
        guard tab.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = L10n.text("Сохранить изменения в «\(tab.title)»?")
        alert.informativeText = L10n.text("Если не сохранить, правки будут потеряны.")
        alert.addButton(withTitle: L10n.text("Сохранить"))
        alert.addButton(withTitle: L10n.text("Не сохранять"))
        alert.addButton(withTitle: L10n.text("Отмена"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard let file = tab.file else { return saveAs(tabID: tab.id) }
            do {
                try tab.markdown.write(to: file, atomically: true, encoding: .utf8)
                if let i = tabs.firstIndex(where: { $0.id == tab.id }) { tabs[i].savedMarkdown = tab.markdown }
                return true
            } catch {
                message = L10n.text("Ошибка сохранения: \(error.localizedDescription)")
                return false
            }
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    private func ask(title: String, value: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: L10n.text("ОК"))
        alert.addButton(withTitle: L10n.text("Отмена"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    private func askFolderName(title: String, value: String) -> String? {
        guard let name = ask(title: title, value: value)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard Files.isVisibleFolderName(name) else {
            message = L10n.text("Выберите имя, которое будет видно в дереве папок. Имена с точкой в начале, косой чертой или двоеточием не подходят.")
            return nil
        }
        return name
    }
}
