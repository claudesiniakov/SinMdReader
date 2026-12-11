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

/// Открытый документ. Вкладки хранят текст в памяти, поэтому переключение между ними
/// не теряет несохранённые правки; редактор (один веб-вид) показывает активную вкладку.
struct DocumentTab: Identifiable {
    let id: UUID
    /// nil — демо-документ, файла на диске нет.
    var file: URL?
    var markdown: String
    var savedMarkdown: String

    var isDirty: Bool { file != nil && markdown != savedMarkdown }
    var title: String { file?.lastPathComponent ?? "Добро пожаловать" }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var projects: [Project] = []
    @Published var selected: URL?
    @Published var tabs: [DocumentTab] = []
    @Published var activeTabID: DocumentTab.ID?
    @Published var mode: EditorMode = .read
    @Published var toc: [TocItem] = []
    @Published var activeMarks: Set<String> = []
    /// Содержание во всплывающем окне компактной панели.
    @Published var showTocPopover = false
    @Published var panel = PanelState(rawValue: UserDefaults.standard.string(forKey: "rightPanel") ?? "") ?? .open {
        didSet { UserDefaults.standard.set(panel.rawValue, forKey: "rightPanel") }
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
    var title: String { activeTab?.title ?? "Добро пожаловать" }

    var subtitle: String {
        guard let file = currentFile else { return "демо-документ" }
        let folder = projects.first { file.path.hasPrefix($0.id.path) }
        let shown = folder.map { file.path.replacingOccurrences(of: $0.id.deletingLastPathComponent().path + "/", with: "") }
        return (shown ?? file.path) + (isDirty ? " • не сохранено" : "")
    }

    var words: Int {
        markdown.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).count
    }

    private init() {
        editor = WebEditor()
        editor.onChange = { [weak self] markdown in self?.markdown = markdown }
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
        editor.load(markdown: demo.markdown)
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
        if command == "link" {
            if let href = ask(title: "Адрес ссылки", value: "https://") { editor.setLink(href) }
            return
        }
        editor.run(command: command)
    }

    func goto(_ item: TocItem) {
        editor.goto(heading: item.id)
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
        panel.allowsMultipleSelection = false
        panel.prompt = "Открыть"
        panel.message = "Выберите папку с Markdown-файлами"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let project = Files.project(at: url)
        projects.removeAll { $0.id == project.id }
        projects.append(project)
        if (project.root.children ?? []).isEmpty {
            message = "В папке нет Markdown-файлов"
        } else if let first = Files.firstFile(in: project.root) {
            open(first)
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
        editor.load(markdown: tab.markdown)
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
        let panel = NSSavePanel()
        panel.nameFieldStringValue = currentFile?.lastPathComponent ?? "Без названия.md"
        panel.directoryURL = projects.last?.id
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.isEmpty { url = url.appendingPathExtension("md") }
        do {
            try markdown.write(to: url, atomically: true, encoding: .utf8)
            if let i = activeIndex {
                tabs[i].file = url
                tabs[i].savedMarkdown = tabs[i].markdown
            }
            selected = url
            refresh()
            message = "Сохранено"
        } catch {
            message = "Ошибка сохранения: \(error.localizedDescription)"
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
        guard tab.isDirty, let file = tab.file else { return true }
        let alert = NSAlert()
        alert.messageText = "Сохранить изменения в «\(file.lastPathComponent)»?"
        alert.informativeText = "Если не сохранить, правки будут потеряны."
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Не сохранять")
        alert.addButton(withTitle: "Отмена")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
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
}
