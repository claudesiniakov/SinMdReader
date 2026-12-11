import SwiftUI

/// Файлы из Finder (двойной щелчок, «Открыть с помощью», перетаскивание на иконку в Dock)
/// приходят событием «открыть документ», а не через окно SwiftUI.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: \.isFileURL) else { return }
        Task { @MainActor in
            AppState.shared.openFromFinder(url)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in AppState.shared.applyTheme() }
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
        // Одно окно: документ и редактор у приложения одни, а WindowGroup на каждый файл
        // из Finder открывал бы новое окно с тем же веб-редактором.
        Window("SinMdReader", id: "main") {
            ContentView()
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
        }
    }
}

struct AppCommands: Commands {
    @ObservedObject var state: AppState
    @ObservedObject var updater: Updater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Проверить обновления…") { updater.checkFromMenu() }
                .disabled(updater.isBusy)
            Toggle("Проверять обновления автоматически", isOn: $updater.autoCheck)
        }
        CommandGroup(replacing: .newItem) {
            Button("Новый файл…") { state.newFile() }
                .keyboardShortcut("n")
            Button("Добавить папки…") { state.openFolder() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Сохранить") { state.save() }
                .keyboardShortcut("s")
                .disabled(!state.canSave)
            Button("Сохранить как…") { state.saveAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandGroup(after: .saveItem) {
            Button("Закрыть вкладку") { state.closeActiveTab() }
                .keyboardShortcut("w")
            Button("Следующая вкладка") { state.selectTab(offset: 1) }
                .keyboardShortcut(KeyEquivalent.tab, modifiers: .control)
            Button("Предыдущая вкладка") { state.selectTab(offset: -1) }
                .keyboardShortcut(KeyEquivalent.tab, modifiers: [.control, .shift])
        }
        CommandMenu("Режим") {
            ForEach(Array(EditorMode.allCases.enumerated()), id: \.element.id) { index, mode in
                Button(mode.title) { state.setMode(mode) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            Picker("Тема", selection: $state.theme) {
                ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
            }
            Picker("Правая панель", selection: $state.panel) {
                ForEach(PanelState.allCases) { Text($0.title).tag($0) }
            }
            Button("Переключить правую панель") { state.panel = state.panel.next }
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
