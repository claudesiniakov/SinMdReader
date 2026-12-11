import SwiftUI

/// Окно «Настройки» (⌘, или кнопка внизу правой панели): то же, что в меню, в одном месте.
struct SettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var updater: Updater

    var body: some View {
        Form {
            Section("Оформление") {
                Picker("Тема", selection: $state.theme) {
                    ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Правая панель", selection: $state.panel) {
                    ForEach(PanelState.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Обновления") {
                Toggle("Проверять автоматически (не чаще раза в сутки)", isOn: $updater.autoCheck)
                HStack {
                    Text("Установлена версия \(updater.currentVersionString)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let badge = updater.badge {
                        Button(badge) { updater.showSheet = true }
                    }
                    Button("Проверить сейчас") { updater.checkFromMenu() }
                        .disabled(updater.isBusy)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .navigationTitle("Настройки")
    }
}

/// Кнопка внизу правой панели, открывает окно настроек.
struct SettingsButton: View {
    @EnvironmentObject private var state: AppState
    var compact = false

    var body: some View {
        Button { state.showSettings() } label: {
            if compact {
                Image(systemName: "gearshape").frame(maxWidth: .infinity, minHeight: 20)
            } else {
                Label("Настройки", systemImage: "gearshape").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .help("Настройки (⌘,)")
        .accessibilityLabel("Настройки")
    }
}
