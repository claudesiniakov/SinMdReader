import SwiftUI

@main
struct SinMdReaderApp: App {
    @StateObject private var state = AppState.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 860, minHeight: 540)
        }
        .windowToolbarStyle(.unified)
        .commands {
            AppCommands(state: state)
        }
    }
}

struct AppCommands: Commands {
    @ObservedObject var state: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Новый файл…") { state.newFile() }
                .keyboardShortcut("n")
            Button("Открыть папку…") { state.openFolder() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Сохранить") { state.save() }
                .keyboardShortcut("s")
                .disabled(!state.isDirty)
            Button("Сохранить как…") { state.saveAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        CommandMenu("Режим") {
            ForEach(Array(EditorMode.allCases.enumerated()), id: \.element.id) { index, mode in
                Button(mode.title) { state.setMode(mode) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            Button(state.dark ? "Светлая тема" : "Тёмная тема") { state.toggleTheme() }
            Button("Инструменты и содержание") { state.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
