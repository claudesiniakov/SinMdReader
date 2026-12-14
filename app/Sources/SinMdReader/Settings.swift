import SwiftUI

enum SettingsTab: Hashable {
    case general, shortcuts
}

enum SidebarTextSize: String, CaseIterable {
    case small, regular, large

    static let defaultsKey = "sidebarTextSize"

    var title: String {
        switch self {
        case .small: "Мелкий"
        case .regular: "Обычный"
        case .large: "Крупный"
        }
    }

    var font: Font? {
        switch self {
        case .small: .system(size: 11)
        case .regular: nil
        case .large: .system(size: 16)
        }
    }
}

enum SidebarDensity: String, CaseIterable {
    case regular, compact

    static let defaultsKey = "sidebarDensity"

    var title: String {
        switch self {
        case .regular: "Обычная"
        case .compact: "Компактная"
        }
    }

    var indent: CGFloat { self == .compact ? 13 : 16 }
    var iconFont: Font? { self == .compact ? .system(size: 12) : nil }
}

/// Окно «Настройки» (⌘, или кнопка внизу правой панели): то же, что в меню, в одном месте.
struct SettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var updater: Updater
    @AppStorage(SidebarTextSize.defaultsKey) private var sidebarTextSize = SidebarTextSize.regular
    @AppStorage(SidebarDensity.defaultsKey) private var sidebarDensity = SidebarDensity.compact

    var body: some View {
        TabView(selection: $state.settingsTab) {
            generalSettings
                .tabItem { Label("Основные", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            ShortcutSettingsView(state: state)
                .tabItem { Label("Горячие клавиши", systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
        }
        .frame(width: 490, height: 510)
        .navigationTitle("Настройки")
    }

    private var generalSettings: some View {
        Form {
            Section("Оформление") {
                Picker("Тема", selection: $state.theme) {
                    ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Stepper(value: Binding(get: { state.documentFontSize }, set: { state.setDocumentFontSize($0) }),
                        in: AppState.documentFontSizes) {
                    LabeledContent("Размер шрифта документа", value: "\(state.documentFontSize)")
                        .monospacedDigit()
                }
                Picker("Шрифт левой панели", selection: $sidebarTextSize) {
                    ForEach(SidebarTextSize.allCases, id: \.self) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Плотность левой панели", selection: $sidebarDensity) {
                    ForEach(SidebarDensity.allCases, id: \.self) { density in
                        Text(density.title).tag(density)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Правая панель", selection: $state.panel) {
                    ForEach(PanelState.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Порядок в правой панели") {
                ForEach(state.inspectorOrder) { section in
                    inspectorOrderRow(section)
                }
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
    }

    private func inspectorOrderRow(_ section: InspectorSection) -> some View {
        HStack {
            Text(section.title)
            Spacer()
            Button { state.moveInspectorSection(section, by: -1) } label: {
                Label("Переместить «\(section.title)» вверх", systemImage: "arrow.up").labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .hoverHint("Переместить вверх")
            .disabled(state.inspectorOrder.first == section)
            Button { state.moveInspectorSection(section, by: 1) } label: {
                Label("Переместить «\(section.title)» вниз", systemImage: "arrow.down").labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .hoverHint("Переместить вниз")
            .disabled(state.inspectorOrder.last == section)
        }
    }
}

/// Кнопка внизу правой панели, открывает окно настроек.
struct SettingsButton: View {
    @EnvironmentObject private var state: AppState
    var compact = false

    var body: some View {
        Button { state.showSettings() } label: {
            if compact {
                Image(systemName: "gearshape")
            } else {
                Label("Настройки", systemImage: "gearshape").frame(maxWidth: .infinity)
            }
        }
        .inspectorButtonStyle(compact: compact)
        .hoverHint("Настройки (⌘,)")
        .accessibilityLabel("Настройки")
    }
}
