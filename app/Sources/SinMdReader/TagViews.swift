import SwiftUI

private extension DocumentTagColor {
    var title: String {
        switch self {
        case .red: L10n.text("Красный")
        case .orange: L10n.text("Оранжевый")
        case .yellow: L10n.text("Жёлтый")
        case .green: L10n.text("Зелёный")
        case .teal: L10n.text("Бирюзовый")
        case .blue: L10n.text("Синий")
        case .purple: L10n.text("Фиолетовый")
        case .gray: L10n.text("Серый")
        }
    }

    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .purple: .purple
        case .gray: .gray
        }
    }
}

private struct TagDot: View {
    let color: DocumentTagColor
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color.color)
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct TagIcon: View {
    let color: DocumentTagColor
    var filled = true

    var body: some View {
        Image(systemName: filled ? "tag.fill" : "tag")
            .foregroundStyle(color.color)
            .accessibilityHidden(true)
    }
}

private struct TagLabel: View {
    let tag: DocumentTag
    var showsTagIcon = false

    var body: some View {
        HStack(spacing: 6) {
            if showsTagIcon {
                TagIcon(color: tag.color)
            } else {
                TagDot(color: tag.color)
            }
            Text(tag.name).lineLimit(1)
        }
    }
}

struct SidebarTagFilter<Search: View>: View {
    let tags: [DocumentTag]
    @Binding var selected: Set<UUID>
    let textFont: Font?
    @ViewBuilder let search: () -> Search
    @State private var showFilters = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                search()
                    .frame(maxWidth: .infinity)
                filterButton
            }
            if !selected.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(tags.filter { selected.contains($0.id) }) { tag in
                            Button { selected.remove(tag.id) } label: {
                                HStack(spacing: 5) {
                                    TagLabel(tag: tag, showsTagIcon: true).frame(maxWidth: 110)
                                    Image(systemName: "xmark").font(.caption2)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L10n.text("Снять фильтр «\(tag.name)»"))
                            .help(L10n.text("Снять фильтр «\(tag.name)»"))
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.borderless)
        .font(textFont ?? .callout)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var filterButton: some View {
        Button { showFilters.toggle() } label: {
            Label(L10n.text("Фильтр по тегам"), systemImage: selected.isEmpty ? "tag" : "tag.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(selected.isEmpty ? Color.secondary : Color.accentColor)
                .frame(minWidth: 28)
                .padding(.vertical, 6)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(selected.isEmpty ? L10n.text("Теги не выбраны") : L10n.text("Выбрано тегов: \(selected.count)"))
        .hoverHint(L10n.text("Фильтр по тегам"))
        .popover(isPresented: $showFilters, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if tags.isEmpty {
                    Text(L10n.text("Добавьте тег через контекстное меню."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(tags) { tag in
                                Toggle(isOn: Binding(get: { selected.contains(tag.id) }, set: {
                                    if $0 { selected.insert(tag.id) }
                                    else { selected.remove(tag.id) }
                                })) {
                                    TagLabel(tag: tag, showsTagIcon: true)
                                }
                                .toggleStyle(.checkbox)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 240)
                    Button(L10n.text("Сбросить фильтр")) { selected.removeAll() }
                        .disabled(selected.isEmpty)
                }
            }
            .padding(12)
            .frame(width: 240)
        }
    }
}

struct SidebarTagMarkers: View {
    let matches: [DocumentTagMatch]

    var body: some View {
        if !matches.isEmpty {
            let sorted = matches.filter(\.isDirect) + matches.filter { !$0.isDirect }
            let summary = sorted.map { match in
                let folders = match.folders.map(\.lastPathComponent).joined(separator: ", ")
                return match.isDirect ? match.tag.name : L10n.text("\(match.tag.name) — от папки \(folders)")
            }.joined(separator: "\n")
            HStack(spacing: 4) {
                ForEach(sorted.prefix(2)) { match in
                    TagIcon(color: match.tag.color, filled: match.isDirect)
                        .font(.caption2)
                }
                if sorted.count > 2 {
                    Text("+\(sorted.count - 2)").font(.caption2.monospacedDigit())
                }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            .help(summary)
        }
    }
}

struct TabTagStripe: View {
    let matches: [DocumentTagMatch]

    var body: some View {
        if !matches.isEmpty {
            VStack(spacing: 1) {
                ForEach(matches.prefix(3)) { match in
                    Capsule()
                        .fill(match.tag.color.color)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 2)
            .padding(.vertical, 4)
            .padding(.leading, 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct TabTagIndicator: View {
    let matches: [DocumentTagMatch]
    let isNote: Bool
    @State private var showTags = false

    var body: some View {
        if let first = matches.first {
            Button { showTags.toggle() } label: {
                HStack(spacing: 3) {
                    TagIcon(color: first.tag.color)
                    if matches.count > 1 {
                        Text(matches.count, format: .number)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 16, minHeight: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isNote ? L10n.text("Теги заметки") : L10n.text("Теги документа"))
            .accessibilityValue(matches.map(\.tag.name).joined(separator: ", "))
            .hoverHint(isNote ? L10n.text("Теги заметки") : L10n.text("Теги документа"))
            .popover(isPresented: $showTags, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(matches) { match in
                            VStack(alignment: .leading, spacing: 2) {
                                TagLabel(tag: match.tag)
                                if match.isDirect {
                                    Text(isNote ? L10n.text("На заметке") : L10n.text("На файле")).font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(match.folders, id: \.self) { folder in
                                    Text(L10n.text("От папки «\(folder.lastPathComponent)»"))
                                        .font(.caption).foregroundStyle(.secondary).help(folder.path)
                                }
                            }
                            .font(.callout)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .frame(width: 240)
                .frame(maxHeight: 280)
            }
        }
    }
}

struct TagManager: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    let target: DocumentTagTarget
    @State private var draft: DocumentTag?
    @State private var removal: DocumentTag?
    @State private var showPalette = false

    private var title: String {
        switch target.kind {
        case .file: L10n.text("Теги файла «\(target.url.lastPathComponent)»")
        case .folder: L10n.text("Теги папки «\(target.url.lastPathComponent)»")
        case .note: L10n.text("Теги заметки «\(Note(id: target.url).title)»")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .help(target.url.path)
            if state.documentTags.definitions.isEmpty {
                Text(L10n.text("Тегов пока нет")).foregroundStyle(.secondary)
            } else {
                let assignedIDs = state.documentTags.directIDs(at: target.url)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(state.documentTags.definitions) { tag in
                            HStack {
                                Toggle(isOn: Binding(get: { assignedIDs.contains(tag.id) }, set: { assigned in
                                    state.updateDocumentTags { $0.set(tag.id, on: target.url, assigned: assigned) }
                                })) {
                                    TagLabel(tag: tag)
                                }
                                .toggleStyle(.checkbox)
                                Spacer()
                                Button { draft = tag } label: {
                                    Label(L10n.text("Изменить тег"), systemImage: "pencil").labelStyle(.iconOnly)
                                }
                                .buttonStyle(.borderless)
                                .hoverHint(L10n.text("Изменить название или цвет"))
                            }
                            .frame(height: 27)
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(height: CGFloat(min(state.documentTags.definitions.count, 6)) * 29)
            }

            if let draft {
                editFields(for: draft)
            } else {
                HStack {
                    Button(L10n.text("Новый тег…")) { draft = DocumentTag(name: "", color: .blue) }
                    Spacer()
                    Button(L10n.text("Готово")) { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 420)
        .alert(L10n.text("Удалить тег «\(removal?.name ?? "")»?"),
               isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { tag in
            Button(L10n.text("Удалить тег"), role: .destructive) {
                state.updateDocumentTags { $0.remove(tag.id) }
                draft = nil
            }
            Button(L10n.text("Отмена"), role: .cancel) {}
        } message: { _ in
            Text(L10n.text("Тег будет снят со всех файлов, папок и заметок."))
        }
    }

    private func editFields(for tag: DocumentTag) -> some View {
        let existing = state.documentTags.definitions.first { $0.id == tag.id }
        let isNew = existing == nil
        let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSave = state.documentTags.allowsName(name, except: tag.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(L10n.text("Название тега"), text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 }))
                    .textFieldStyle(.roundedBorder)
                Button { showPalette.toggle() } label: {
                    HStack(spacing: 6) {
                        TagDot(color: tag.color, size: 12)
                        Text(tag.color.title)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }
                .accessibilityLabel(L10n.text("Цвет тега"))
                .accessibilityValue(tag.color.title)
                .popover(isPresented: $showPalette, arrowEdge: .bottom) {
                    VStack(spacing: 2) {
                        ForEach(DocumentTagColor.allCases) { color in
                            Button {
                                draft?.color = color
                                showPalette = false
                            } label: {
                                HStack(spacing: 8) {
                                    TagDot(color: color, size: 12)
                                    Text(color.title)
                                    Spacer()
                                    if color == tag.color {
                                        Image(systemName: "checkmark").accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(color == tag.color ? Color.accentColor.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 4))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(color == tag.color ? .isSelected : [])
                        }
                    }
                    .padding(8)
                    .frame(width: 166)
                }
            }
            if !name.isEmpty && !canSave {
                Text(L10n.text("Тег с таким названием уже есть.")).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let existing {
                    Button(L10n.text("Удалить тег…"), role: .destructive) { removal = existing }
                }
                Spacer()
                Button(L10n.text("Отмена")) { draft = nil }.keyboardShortcut(.cancelAction)
                Button(isNew ? L10n.text("Создать и назначить") : L10n.text("Сохранить")) {
                    var edited = tag
                    edited.name = name
                    state.updateDocumentTags {
                        $0.save(edited)
                        if isNew { $0.set(edited.id, on: target.url, assigned: true) }
                    }
                    draft = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
    }
}
