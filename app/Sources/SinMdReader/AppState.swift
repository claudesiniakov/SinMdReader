import SwiftUI
import AppKit

/// Тема: как в системе (по умолчанию) или выбранная вручную — для окна и документа сразу.
enum ThemeChoice: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Как в системе"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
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

/// Правая панель: инструменты и содержание целиком, только иконки или ничего.
enum PanelState: String, CaseIterable, Identifiable {
    case open, compact, closed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: return "Открыта"
        case .compact: return "Компактная"
        case .closed: return "Скрыта"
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
        case .tools: return "Инструменты"
        case .contents: return "Содержание"
        case .diagrams: return "Диаграммы"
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

    var isDemo: Bool { file == nil && !startedBlank }
    var isUntitled: Bool { file == nil && startedBlank }
    var isDirty: Bool { !isDemo && markdown != savedMarkdown }
    var title: String { file?.lastPathComponent ?? (isUntitled ? "Без названия" : "Добро пожаловать") }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published private(set) var projects: [Project] = []
    @Published private(set) var archivedFolders: [URL] = []
    @Published private var folderExpansion: [String: Bool] = [:]
    private let sidebarDefaults: UserDefaults?
    private static let sidebarKey = "sidebarFolders"
    @Published var selected: URL?
    @Published var tabs: [DocumentTab] = []
    @Published var activeTabID: DocumentTab.ID?
    @Published var mode: EditorMode = .read
    @Published var toc: [TocItem] = []
    @Published var diagramDraft: DiagramDraft?
    @Published var activeMarks: Set<String> = []
    /// Содержание во всплывающем окне компактной панели.
    @Published var showTocPopover = false
    @Published var panel = PanelState(rawValue: UserDefaults.standard.string(forKey: "rightPanel") ?? "") ?? .open {
        didSet { UserDefaults.standard.set(panel.rawValue, forKey: "rightPanel") }
    }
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
            UserDefaults.standard.set(theme.rawValue, forKey: "theme")
            applyTheme()
        }
    }
    private var appearanceObservation: NSKeyValueObservation?
    @Published var message: String?

    let editor: WebEditor
    /// Открывает главное окно, если его закрыли; задаётся окном при появлении.
    var reopenWindow: (() -> Void)?
    /// Открывает окно настроек (системное действие SwiftUI); задаётся окном при появлении.
    var openSettingsAction: (() -> Void)?

    func showSettings() { openSettingsAction?() }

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
    var canSave: Bool { isDirty || activeTab?.isUntitled == true }
    var title: String { activeTab?.title ?? "Добро пожаловать" }

    var subtitle: String {
        guard let file = currentFile else { return activeTab?.isUntitled == true ? "Новый документ" : "демо-документ" }
        let folder = projects.first { Files.contains(file, in: $0.id) }
        let shown = folder.flatMap { $0.id.path == "/" ? nil : $0 }.map {
            file.standardizedFileURL.pathComponents.dropFirst($0.id.pathComponents.count - 1).joined(separator: "/")
        }
        return (shown ?? file.path) + (isDirty ? " • не сохранено" : "")
    }

    var words: Int {
        markdown.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count
    }

    private init() {
        editor = WebEditor()
        sidebarDefaults = ProcessInfo.processInfo.environment["SINMD_SELFCHECK"] == "1" ? nil : .standard
        if let data = sidebarDefaults?.data(forKey: Self.sidebarKey),
           let folders = try? JSONDecoder().decode(SidebarFolders.self, from: data) {
            projects = folders.projects.map { Files.project(at: $0) }
            archivedFolders = folders.archive
            folderExpansion = folders.expansion
        }
        editor.onChange = { [weak self] id, markdown in
            guard let self, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
            tabs[index].markdown = markdown
        }
        editor.onToc = { [weak self] items in self?.toc = items }
        editor.onMarks = { [weak self] marks in self?.activeMarks = marks }
        editor.onLink = { url in
            guard url.scheme == "http" || url.scheme == "https" || url.scheme == "mailto" else { return }
            NSWorkspace.shared.open(url)
        }
        let demo = Self.demoTab()
        tabs = [demo]
        activeTabID = demo.id
        applyTheme()
        editor.load(markdown: demo.markdown, documentID: demo.id)
        editor.setMode(mode)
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
        mode = newMode
        editor.setMode(newMode)
    }

    func run(_ command: String) {
        if command == "diagram" {
            startDiagram(.mermaid)
            return
        }
        if command == "link" {
            if let href = ask(title: "Адрес ссылки", value: "https://") { editor.setLink(href) }
            return
        }
        editor.run(command: command)
    }

    func goto(_ item: TocItem) {
        editor.goto(heading: item.id)
    }

    func startDiagram(_ type: DiagramSyntax) {
        guard let activeTabID else { return }
        diagramDraft = DiagramDraft(syntax: type, documentID: activeTabID)
    }

    func insertDiagram(_ code: String, draft: DiagramDraft) {
        guard let tab = tabs.first(where: { $0.id == draft.documentID }) else {
            message = "Вкладка, для которой создана диаграмма, уже закрыта."
            return
        }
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

    /// Кнопка темы: переключает на противоположную видимой и запоминает выбор.
    func toggleTheme() {
        theme = dark ? .light : .dark
    }

    /// Ставит тему окну и документу. До окончания запуска оформление системы ещё не известно,
    /// поэтому тема уточняется по наблюдению за `effectiveAppearance`.
    func applyTheme() {
        guard let app = NSApp else { return }
        app.appearance = theme.appearance
        syncDark(with: app.effectiveAppearance)
        if appearanceObservation == nil {
            appearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] app, _ in
                let appearance = app.effectiveAppearance
                Task { @MainActor in self?.syncDark(with: appearance) }
            }
        }
    }

    private func syncDark(with appearance: NSAppearance) {
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if isDark != dark || !themeSent {
            dark = isDark
            themeSent = true
            editor.setTheme(dark: isDark)
        }
    }
    private var themeSent = false

    // MARK: Files

    func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Добавить"
        panel.message = "Выберите папки для левой панели"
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

    func newSubfolder(in folder: URL) {
        guard let name = askFolderName(title: "Новая подпапка", value: "Новая папка") else { return }
        do {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name, isDirectory: true),
                                                    withIntermediateDirectories: false)
            setFolderExpanded(folder, true)
            refresh()
        } catch {
            message = "Не удалось создать папку: \(error.localizedDescription)"
        }
    }

    func renameFolder(_ folder: URL) {
        guard let name = askFolderName(title: "Переименовать папку", value: folder.lastPathComponent) else { return }
        do {
            try renameFolder(folder, to: name)
        } catch {
            message = "Не удалось переименовать папку: \(error.localizedDescription)"
        }
    }

    func renameFolder(_ folder: URL, to name: String) throws {
        guard Files.isVisibleFolderName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        guard name != folder.lastPathComponent else { return }
        let destination = folder.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: destination)

        func relocated(_ url: URL) -> URL { Files.relocating(url, from: folder, to: destination) }
        projects = projects.map { Files.project(at: relocated($0.id)) }
        archivedFolders = archivedFolders.map(relocated)
        let expansion = folderExpansion
        folderExpansion = expansion.filter { !Files.contains(URL(fileURLWithPath: $0.key), in: folder) }
        for (path, expanded) in expansion {
            let newPath = relocated(URL(fileURLWithPath: path, isDirectory: true)).path
            if newPath != path { folderExpansion[newPath] = expanded }
        }
        for index in tabs.indices {
            tabs[index].file = tabs[index].file.map(relocated)
        }
        selected = selected.map(relocated)
        saveSidebar()
    }

    func trashFolder(_ folder: URL) {
        let alert = NSAlert()
        alert.messageText = "Переместить «\(folder.lastPathComponent)» в Корзину?"
        alert.informativeText = "В Корзину попадёт папка со всем содержимым."
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "В Корзину").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }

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
            if tabs.isEmpty { tabs.append(Self.demoTab()) }
            if activeTab == nil { activate(tabs[min(previousIndex, tabs.count - 1)].id) }
            refresh()
            saveSidebar()
        } catch {
            message = "Не удалось переместить папку в Корзину: \(error.localizedDescription)"
        }
    }

    func openIfFile(_ url: URL) {
        selected = url
        guard Files.isMarkdown(url) else { return }
        open(url)
    }

    func openFromFinder(_ url: URL) {
        open(url)
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { reopenWindow?() }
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

    func open(_ url: URL) {
        // Уже открытый файл не читается с диска заново: в его вкладке могут быть правки.
        if let existing = tabs.first(where: { $0.file == url }) {
            selected = url
            if existing.id != activeTabID { activate(existing.id) }
            return
        }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let tab = DocumentTab(id: UUID(), file: url, markdown: text, savedMarkdown: text)
            tabs.append(tab)
            activate(tab.id)
        } catch {
            message = "Не удалось открыть файл: \(error.localizedDescription)"
        }
    }

    func activate(_ id: DocumentTab.ID) {
        guard let tab = tabs.first(where: { $0.id == id }), activeTabID != id else { return }
        activeTabID = id
        selected = tab.file
        showTocPopover = false
        editor.load(markdown: tab.markdown, documentID: tab.id)
    }

    func closeActiveTab() {
        if let id = activeTabID { closeTab(id) }
    }

    /// Закрывает вкладку; с правками — спрашивает о сохранении. Последняя вкладка
    /// заменяется демо-документом, чтобы редактор не оставался пустым.
    func closeTab(_ id: DocumentTab.ID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        guard confirmClosing(tabs[i]) else { return }
        let wasActive = activeTabID == id
        tabs.remove(at: i)
        if tabs.isEmpty { tabs.append(Self.demoTab()) }
        if wasActive { activate(tabs[min(i, tabs.count - 1)].id) }
    }

    func closeOtherTabs(_ keep: DocumentTab.ID) {
        for tab in tabs where tab.id != keep { closeTab(tab.id) }
    }

    func selectTab(offset: Int) {
        guard let i = activeIndex, tabs.count > 1 else { return }
        activate(tabs[(i + offset + tabs.count) % tabs.count].id)
    }

    func save() {
        guard let url = currentFile else {
            saveAs()
            return
        }
        do {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
            savedMarkdown = markdown
            message = "Сохранено"
        } catch {
            message = "Ошибка сохранения: \(error.localizedDescription)"
        }
    }

    func saveAs() {
        guard let id = activeTabID, saveAs(tabID: id) else { return }
        message = "Сохранено"
    }

    private func saveAs(tabID: DocumentTab.ID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = tab.file?.lastPathComponent ?? "Без названия.md"
        panel.directoryURL = projects.last?.id
        guard panel.runModal() == .OK, var url = panel.url,
              let index = tabs.firstIndex(where: { $0.id == tabID }) else { return false }
        if url.pathExtension.isEmpty {
            url = url.appendingPathExtension("md")
            guard !FileManager.default.fileExists(atPath: url.path) else {
                message = "«\(url.lastPathComponent)» уже существует. Укажите полное имя с расширением."
                return false
            }
        }
        let destination = url.resolvingSymlinksInPath().path
        guard !tabs.contains(where: { $0.id != tabID && $0.file?.resolvingSymlinksInPath().path == destination }) else {
            message = "Этот файл уже открыт в другой вкладке. Выберите другое имя."
            return false
        }
        do {
            try tabs[index].markdown.write(to: url, atomically: true, encoding: .utf8)
            tabs[index].file = url
            tabs[index].savedMarkdown = tabs[index].markdown
            if activeTabID == tabID { selected = url }
            refresh()
            return true
        } catch {
            message = "Ошибка сохранения: \(error.localizedDescription)"
            return false
        }
    }

    func newFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Без названия.md"
        panel.directoryURL = currentFile?.deletingLastPathComponent() ?? projects.last?.id
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.isEmpty { url = url.appendingPathExtension("md") }
        let name = url.deletingPathExtension().lastPathComponent
        do {
            try "# \(name)\n\n".write(to: url, atomically: true, encoding: .utf8)
            refresh()
            open(url)
            setMode(.wysiwyg)
        } catch {
            message = "Не удалось создать файл: \(error.localizedDescription)"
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
        alert.messageText = "Сохранить изменения в «\(tab.title)»?"
        alert.informativeText = "Если не сохранить, правки будут потеряны."
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Не сохранять")
        alert.addButton(withTitle: "Отмена")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard let file = tab.file else { return saveAs(tabID: tab.id) }
            do {
                try tab.markdown.write(to: file, atomically: true, encoding: .utf8)
                if let i = tabs.firstIndex(where: { $0.id == tab.id }) { tabs[i].savedMarkdown = tab.markdown }
                return true
            } catch {
                message = "Ошибка сохранения: \(error.localizedDescription)"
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
        alert.addButton(withTitle: "ОК")
        alert.addButton(withTitle: "Отмена")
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
            message = "Выберите имя, которое будет видно в дереве папок. Имена с точкой в начале, косой чертой или двоеточием не подходят."
            return nil
        }
        return name
    }
}
