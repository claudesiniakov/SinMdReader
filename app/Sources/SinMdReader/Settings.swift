import SwiftUI

enum SettingsTab: Hashable {
    case general, styles, shortcuts
}

extension AppearanceStyle {
    var preview: (background: Color, text: Color, accent: Color) {
        switch self {
        case .white: (Self.color(0xffffff), Self.color(0x1f2328), Self.color(0x3b6cf6))
        case .paper: (Self.color(0xfaf4e7), Self.color(0x352b20), Self.color(0x8e3f20))
        case .githubLight: (Self.color(0xffffff), Self.color(0x1f2328), Self.color(0x0969da))
        case .graphite: (Self.color(0x1e2026), Self.color(0xe6e8eb), Self.color(0x6d95ff))
        case .night: (Self.color(0x101a2b), Self.color(0xe5eefc), Self.color(0x86c9ff))
        case .fallout: (Self.color(0x09130b), Self.color(0xbbf5bd), Self.color(0x69f58a))
        case .dracula: (Self.color(0x282a36), Self.color(0xf8f8f2), Self.color(0xbd93f9))
        case .blulocoDark: (Self.color(0x282c34), Self.color(0xabb2bf), Self.color(0x10b1fe))
        }
    }

    var panelColor: Color? {
        switch self {
        case .white, .graphite: nil
        case .paper: Self.color(0xefe7d5)
        case .githubLight: Self.color(0xf6f8fa)
        case .night: Self.color(0x17243b)
        case .fallout: Self.color(0x142718)
        case .dracula: Self.color(0x21222c)
        case .blulocoDark: Self.color(0x2d333d)
        }
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255,
              blue: Double(hex & 255) / 255)
    }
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
            stylesSettings
                .tabItem { Label("Стили", systemImage: "paintpalette") }
                .tag(SettingsTab.styles)
            ShortcutSettingsView(state: state)
                .tabItem { Label("Горячие клавиши", systemImage: "keyboard") }
                .tag(SettingsTab.shortcuts)
        }
        .frame(width: 490, height: 510)
        .navigationTitle("Настройки")
    }

    private var stylesSettings: some View {
        Form {
            Section {
                Picker("Тема", selection: $state.theme) {
                    ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Режим оформления")
            } footer: {
                Text("Для светлой и тёмной темы можно выбрать свой стиль.")
            }
            Section("Светлое оформление") {
                styleChoices(AppearanceStyle.lightStyles, selection: $state.lightStyle)
            }
            Section("Тёмное оформление") {
                styleChoices(AppearanceStyle.darkStyles, selection: $state.darkStyle)
            }
        }
        .formStyle(.grouped)
    }

    private func styleChoices(_ styles: [AppearanceStyle], selection: Binding<AppearanceStyle>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
            ForEach(styles) { style in
                let palette = style.preview
                let selected = selection.wrappedValue == style
                Button { selection.wrappedValue = style } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Aa").font(.title2.weight(.semibold)).foregroundStyle(palette.text)
                            Capsule().fill(palette.accent).frame(width: 28, height: 3)
                        }
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .background(palette.background, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.3),
                                              lineWidth: selected ? 2 : 1)
                        }

                        HStack {
                            Text(style.title)
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                        .font(.callout)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var generalSettings: some View {
        Form {
            Section("Оформление") {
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
