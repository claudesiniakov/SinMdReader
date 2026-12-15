import SwiftUI

private struct HelpWindowFocus: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    var isHelpWindow: Bool? {
        get { self[HelpWindowFocus.self] }
        set { self[HelpWindowFocus.self] = newValue }
    }
}

struct HelpView: View {
    static let windowID = "help"

    @ObservedObject var state: AppState
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                section(L10n.text("Открытие файлов"),
                        L10n.text("В разделе «Папки» нажмите «+» и выберите папку с документами. Markdown и TXT также можно открыть из Finder. Файлы TXT отображаются как обычный текст."))
                section(L10n.text("Чтение и редактирование"),
                        L10n.text("«Чтение» показывает оформленный документ, «Редактор» позволяет править его визуально, а «Markdown» открывает исходный текст. Потяните боковую границу документа, чтобы изменить ширину. Двойной щелчок по границе возвращает исходную ширину."))
                section(L10n.text("Вкладки"),
                        L10n.text("Нажмите «+» на полосе вкладок, чтобы открыть новый документ. Чтобы изменить порядок вкладок, перетащите вкладку за название."))
                section(L10n.text("Заметки и теги"),
                        L10n.text("В разделе «Заметки» кнопка «+» создаёт заметку или папку. Через контекстное меню можно переместить заметку или назначить цветной тег. Фильтр по тегам под поиском работает вместе с поиском по имени."))
                section(L10n.text("Поиск и правая панель"),
                        L10n.text("Сочетание \(state.shortcutBinding(for: .findDocument).label) открывает поиск в текущем документе. Правая панель содержит инструменты, содержание и диаграммы. Для печати и экспорта PDF используйте кнопки внизу панели или меню «Файл»."))
                section(L10n.text("Настройки"),
                        L10n.text("В настройках оформления можно выбрать тему, размер шрифта документа и размер шрифта левой панели."))
                Button(L10n.text("Открыть настройки горячих клавиш")) {
                    state.settingsTab = .shortcuts
                    openSettings()
                }
            }
            .padding(24)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 400, minHeight: 320)
        .focusedSceneValue(\.isHelpWindow, true)
    }

    private func section(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(description)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}
