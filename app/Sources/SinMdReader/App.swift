import SwiftUI

/// Файлы из Finder (двойной щелчок, «Открыть с помощью», перетаскивание на иконку в Dock)
/// приходят событием «открыть документ», а не через окно SwiftUI.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var findKeyMonitor: Any?

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: \.isFileURL) else { return }
        Task { @MainActor in
            AppState.shared.openFromFinder(url)
        }
    }

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in AppState.shared.applyTheme() }
        // Handle Find before the focused web editor consumes its own search shortcut.
        findKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let state = AppState.shared
            guard state.canUseDocument, let window = state.editor.webView.window,
                  event.window === window, window.attachedSheet == nil, NSApp.modalWindow == nil else { return event }
            if ShortcutBinding(event: event) == state.shortcutBinding(for: .findDocument) {
                if !event.isARepeat { state.showDocumentFind() }
                return nil
            }
            if state.isDocumentFindVisible && event.characters == "\u{1b}" {
                state.closeDocumentFind()
                return nil
            }
            return event
        }
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        if let findKeyMonitor { NSEvent.removeMonitor(findKeyMonitor) }
        findKeyMonitor = nil
    }

    /// С одной сценой Window закрытие окна завершало бы приложение; оно остаётся работать,
    /// а окно открывается снова из Dock или при открытии файла.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Обновление уже спросило о несохранённых правках перед установкой.
        if case .installing = Updater.shared.state { return .terminateNow }
        return AppState.shared.confirmLeavingCurrent() ? .terminateNow : .terminateCancel
    }
}

@main
struct SinMdReaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState.shared
    @StateObject private var updater = Updater.shared

    var body: some Scene {
        // Одно окно редактирования: документ и редактор у приложения одни, а WindowGroup на каждый файл
        // из Finder открывал бы новое окно с тем же веб-редактором.
        Window("SinMdReader", id: "main") {
            ContentView()
                .environment(\.locale, L10n.locale)
                .environmentObject(state)
                .environmentObject(updater)
                .frame(minWidth: 860, minHeight: 540)
        }
        .windowToolbarStyle(.unified)
        .commands {
            AppCommands(state: state, updater: updater)
        }

        Settings {
            SettingsView(state: state, updater: updater)
                .environment(\.locale, L10n.locale)
        }

        Window(L10n.text("Справка о SinMdReader"), id: HelpView.windowID) {
            HelpView(state: state)
                .environment(\.locale, L10n.locale)
        }
        .defaultSize(width: 620, height: 600)
    }
}

struct AppCommands: Commands {
    @ObservedObject var state: AppState
    @ObservedObject var updater: Updater
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.isHelpWindow) private var isHelpWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button(L10n.text("Проверить обновления…")) { updater.checkFromMenu() }
                .disabled(updater.isBusy)
            Toggle(L10n.text("Проверять обновления автоматически"), isOn: $updater.autoCheck)
        }
        CommandGroup(replacing: .newItem) {
            Button(ShortcutAction.newTab.title) { state.newTab() }
                .keyboardShortcut(state.shortcutBinding(for: .newTab).keyboardShortcut)
            Button(ShortcutAction.newFile.title) { state.newFile() }
                .keyboardShortcut(state.shortcutBinding(for: .newFile).keyboardShortcut)
            Button(ShortcutAction.openFolders.title) { state.openFolder() }
                .keyboardShortcut(state.shortcutBinding(for: .openFolders).keyboardShortcut)
        }
        CommandGroup(replacing: .saveItem) {
            Button(ShortcutAction.save.title) { state.save() }
                .keyboardShortcut(state.shortcutBinding(for: .save).keyboardShortcut)
                .disabled(!state.canSave)
            Button(ShortcutAction.saveAs.title) { state.saveAs() }
                .keyboardShortcut(state.shortcutBinding(for: .saveAs).keyboardShortcut)
                .disabled(!state.canUseDocument)
        }
        CommandGroup(after: .saveItem) {
            if isHelpWindow == true {
                Button(L10n.text("Закрыть справку")) { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w")
            } else {
                Button(ShortcutAction.closeTab.title) { state.closeActiveTab() }
                    .keyboardShortcut(state.shortcutBinding(for: .closeTab).keyboardShortcut)
                    .disabled(state.activeTabID == nil)
            }
            Button(ShortcutAction.nextTab.title) { state.selectTab(offset: 1) }
                .keyboardShortcut(state.shortcutBinding(for: .nextTab).keyboardShortcut)
            Button(ShortcutAction.previousTab.title) { state.selectTab(offset: -1) }
                .keyboardShortcut(state.shortcutBinding(for: .previousTab).keyboardShortcut)
        }
        CommandGroup(replacing: .printItem) {
            Button(ShortcutAction.print.title) { state.outputDocument(.print) }
                .keyboardShortcut(state.shortcutBinding(for: .print).keyboardShortcut)
                .disabled(!state.canUseDocument || state.isPreparingOutput)
            Button(ShortcutAction.exportPDF.title) { state.outputDocument(.pdf) }
                .keyboardShortcut(state.shortcutBinding(for: .exportPDF).keyboardShortcut)
                .disabled(!state.canUseDocument || state.isPreparingOutput)
        }
        CommandGroup(before: .textEditing) {
            Button(ShortcutAction.findDocument.title) { state.showDocumentFind() }
                .keyboardShortcut(state.shortcutBinding(for: .findDocument).keyboardShortcut)
                .disabled(!state.canUseDocument)
        }
        CommandGroup(replacing: .help) {
            Button(L10n.text("Справка о SinMdReader")) { openWindow(id: HelpView.windowID) }
            Button(L10n.text("Горячие клавиши")) { state.showShortcutSettings() }
        }
        CommandMenu(L10n.text("Режим")) {
            ForEach(EditorMode.allCases) { mode in
                Button(mode.title) { state.setMode(mode) }
                    .keyboardShortcut(state.shortcutBinding(for: mode.shortcutAction).keyboardShortcut)
                    .disabled(state.isPlainText)
            }
            Divider()
            Button(ShortcutAction.increaseFont.title) { state.setDocumentFontSize(state.documentFontSize + 1) }
                .keyboardShortcut(state.shortcutBinding(for: .increaseFont).keyboardShortcut)
                .disabled(state.documentFontSize == AppState.documentFontSizes.upperBound)
            Button(ShortcutAction.decreaseFont.title) { state.setDocumentFontSize(state.documentFontSize - 1) }
                .keyboardShortcut(state.shortcutBinding(for: .decreaseFont).keyboardShortcut)
                .disabled(state.documentFontSize == AppState.documentFontSizes.lowerBound)
            Button(ShortcutAction.resetFont.title) { state.setDocumentFontSize(AppState.defaultDocumentFontSize) }
                .keyboardShortcut(state.shortcutBinding(for: .resetFont).keyboardShortcut)
                .disabled(state.documentFontSize == AppState.defaultDocumentFontSize)
            Divider()
            Picker(L10n.text("Тема"), selection: $state.theme) {
                ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
            }
            Picker(L10n.text("Правая панель"), selection: $state.panel) {
                ForEach(PanelState.allCases) { Text($0.title).tag($0) }
            }
            Button(ShortcutAction.toggleInspector.title) { state.panel = state.panel.next }
                .keyboardShortcut(state.shortcutBinding(for: .toggleInspector).keyboardShortcut)
        }
    }
}
