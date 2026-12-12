import AppKit
import SwiftUI

enum ShortcutAction: String, CaseIterable, Identifiable {
    case newTab, newFile, openFolders, save, saveAs, closeTab, nextTab, previousTab
    case findDocument, reading, visualEditor, markdown, toggleInspector, print, exportPDF
    case increaseFont, decreaseFont, resetFont

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newTab: return "Новая вкладка"
        case .newFile: return "Новый файл…"
        case .openFolders: return "Добавить папки…"
        case .save: return "Сохранить"
        case .saveAs: return "Сохранить как…"
        case .closeTab: return "Закрыть вкладку"
        case .nextTab: return "Следующая вкладка"
        case .previousTab: return "Предыдущая вкладка"
        case .findDocument: return "Найти в документе…"
        case .reading: return EditorMode.read.title
        case .visualEditor: return EditorMode.wysiwyg.title
        case .markdown: return EditorMode.source.title
        case .toggleInspector: return "Переключить правую панель"
        case .print: return "Печать…"
        case .exportPDF: return "Экспорт PDF…"
        case .increaseFont: return "Увеличить шрифт"
        case .decreaseFont: return "Уменьшить шрифт"
        case .resetFont: return "Стандартный размер шрифта"
        }
    }

    var defaultBinding: ShortcutBinding {
        switch self {
        case .newTab: return ShortcutBinding("t")
        case .newFile: return ShortcutBinding("n")
        case .openFolders: return ShortcutBinding("o")
        case .save: return ShortcutBinding("s")
        case .saveAs: return ShortcutBinding("s", flags: [.command, .shift])
        case .closeTab: return ShortcutBinding("w")
        case .nextTab: return ShortcutBinding("\t", flags: .control)
        case .previousTab: return ShortcutBinding("\t", flags: [.control, .shift])
        case .findDocument: return ShortcutBinding("f")
        case .reading: return ShortcutBinding("1")
        case .visualEditor: return ShortcutBinding("2")
        case .markdown: return ShortcutBinding("3")
        case .toggleInspector: return ShortcutBinding("i", flags: [.command, .option])
        case .print: return ShortcutBinding("p")
        case .exportPDF: return ShortcutBinding("e", flags: [.command, .shift])
        case .increaseFont: return ShortcutBinding("=")
        case .decreaseFont: return ShortcutBinding("-")
        case .resetFont: return ShortcutBinding("0")
        }
    }
}

extension EditorMode {
    var shortcutAction: ShortcutAction {
        switch self {
        case .read: return .reading
        case .wysiwyg: return .visualEditor
        case .source: return .markdown
        }
    }
}

struct ShortcutBinding: Codable, Equatable {
    static let defaultsKey = "shortcutOverrides"
    private let key: String
    private let modifierMask: UInt

    init(_ key: String, flags: NSEvent.ModifierFlags = .command) {
        self.key = key == "\u{19}" ? "\t" : key.lowercased().precomposedStringWithCanonicalMapping
        modifierMask = flags.intersection([.control, .option, .shift, .command]).rawValue
    }

    init?(event: NSEvent) {
        guard let key = event.characters(byApplyingModifiers: []) else { return nil }
        self.init(key, flags: event.modifierFlags)
        guard isValid else { return nil }
    }

    private var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierMask) }

    var isValid: Bool {
        guard !flags.intersection([.control, .option, .command]).isEmpty,
              key.count == 1 else { return false }
        let printable = CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols)
        return ["\t", "\r", " "].contains(key) || key.unicodeScalars.allSatisfy(printable.contains)
    }

    var keyboardShortcut: KeyboardShortcut {
        var modifiers: EventModifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let equivalent: KeyEquivalent = key == "\t" ? .tab : KeyEquivalent(key.first ?? " ")
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }

    var label: String {
        let keyLabel: String
        switch key {
        case "\t": keyLabel = "⇥"
        case "\r": keyLabel = "↩"
        case " ": keyLabel = "Пробел"
        default: keyLabel = key.uppercased()
        }
        return [flags.contains(.control) ? "⌃" : "",
                flags.contains(.option) ? "⌥" : "",
                flags.contains(.shift) ? "⇧" : "",
                flags.contains(.command) ? "⌘" : "", keyLabel].joined()
    }

    @MainActor
    func conflictingMenuTitle(in menu: NSMenu?) -> String? {
        for item in menu?.items ?? [] {
            let key = item.keyEquivalent
            var flags = item.keyEquivalentModifierMask
            if key != key.lowercased() { flags.insert(.shift) }
            if !key.isEmpty && self == ShortcutBinding(key, flags: flags) {
                return item.title
            }
            if let title = conflictingMenuTitle(in: item.submenu) { return title }
        }
        return nil
    }

    @MainActor
    func apply(toTitle title: String, in menu: NSMenu?) {
        for item in menu?.items ?? [] {
            if item.title == title {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = flags
            }
            apply(toTitle: title, in: item.submenu)
        }
    }
}

struct ShortcutSettingsView: View {
    @ObservedObject var state: AppState
    @State private var recordingAction: ShortcutAction?

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases) { action in
                    LabeledContent(action.title) {
                        Button(state.shortcutBinding(for: action).label) { recordingAction = action }
                            .monospacedDigit()
                            .accessibilityLabel("Изменить сочетание для команды «\(action.title)»")
                            .accessibilityValue(state.shortcutBinding(for: action).label)
                    }
                }
            } footer: {
                Text("Нажмите на сочетание, чтобы изменить его.")
            }
            Button("Восстановить сочетания по умолчанию") { state.resetShortcuts() }
                .disabled(state.shortcutOverrides.isEmpty)
        }
        .formStyle(.grouped)
        .sheet(item: $recordingAction) { action in
            ShortcutRecorderView(action: action, state: state)
        }
    }
}

private struct ShortcutRecorderView: View {
    @Environment(\.dismiss) private var dismiss
    let action: ShortcutAction
    @ObservedObject var state: AppState
    @State private var monitor: Any?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(action.title).font(.headline)
            Text("Нажмите сочетание с ⌘, ⌥ или ⌃.")
            if let error { Text(error).font(.callout).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 350)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard !event.isARepeat else { return nil }
                if event.characters(byApplyingModifiers: []) == "\u{1b}" {
                    dismiss()
                } else if let binding = ShortcutBinding(event: event) {
                    if let conflict = state.assignShortcut(binding, to: action) {
                        error = "Сочетание уже используется командой «\(conflict)»."
                    } else {
                        dismiss()
                    }
                } else {
                    error = "Выберите печатную клавишу, Tab или Return с модификатором."
                }
                return nil
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
