import SwiftUI

private extension DocumentTagColor {
    var title: String {
        switch self {
        case .red: "Красный"
        case .orange: "Оранжевый"
        case .yellow: "Жёлтый"
        case .green: "Зелёный"
        case .teal: "Бирюзовый"
        case .blue: "Синий"
        case .purple: "Фиолетовый"
        case .gray: "Серый"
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

    var body: some View {
        Circle()
            .fill(color.color)
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5) }
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

private struct TagLabel: View {
    let tag: DocumentTag

    var body: some View {
        HStack(spacing: 6) {
            TagDot(color: tag.color)
            Text(tag.name)
        }
    }
}

struct SidebarTagFilter: View {
    let tags: [DocumentTag]
    @Binding var selected: Set<UUID>
    @State private var showFilters = false

    var body: some View {
        HStack {
            Button { showFilters.toggle() } label: {
                Label(selected.isEmpty ? "Теги" : "Теги · \(selected.count)", systemImage: "tag")
            }
            .popover(isPresented: $showFilters, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    if tags.isEmpty {
                        Text("Добавьте тег через меню папки или файла.")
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
                                        TagLabel(tag: tag)
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 240)
                        Button("Сбросить фильтр") { selected.removeAll() }
                            .disabled(selected.isEmpty)
                    }
                }
                .padding(12)
                .frame(width: 240)
            }
            .hoverHint("Фильтр по тегам")
            Spacer(minLength: 0)
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

struct TabTagIndicator: View {
    let matches: [DocumentTagMatch]
    @State private var showTags = false

    var body: some View {
        if let first = matches.first(where: { $0.isDirect }) ?? matches.first {
            Button { showTags.toggle() } label: {
                HStack(spacing: 3) {
                    TagDot(color: first.tag.color)
                    if matches.count > 1 {
                        Text(matches.count, format: .number)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Теги документа")
            .accessibilityValue(matches.map(\.tag.name).joined(separator: ", "))
            .hoverHint("Теги документа")
            .popover(isPresented: $showTags, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(matches) { match in
                            VStack(alignment: .leading, spacing: 2) {
                                TagLabel(tag: match.tag)
                                if match.isDirect {
                                    Text("На файле").font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(match.folders, id: \.self) { folder in
                                    Text("От папки «\(folder.lastPathComponent)»")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Теги · \(target.url.lastPathComponent)")
                .font(.headline)
                .lineLimit(1)
                .help(target.url.path)
            List(state.documentTags.definitions) { tag in
                HStack {
                    Toggle(isOn: Binding(get: { state.documentTags.directIDs(at: target.url).contains(tag.id) },
                                         set: { assigned in
                                             state.updateDocumentTags { $0.set(tag.id, on: target.url, assigned: assigned) }
                                         })) {
                        TagLabel(tag: tag)
                    }
                    .toggleStyle(.checkbox)
                    Spacer()
                    Button { draft = tag } label: {
                        Label("Изменить тег", systemImage: "pencil").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .hoverHint("Изменить название или цвет")
                }
            }
            .overlay {
                if state.documentTags.definitions.isEmpty {
                    Text("Тегов пока нет").foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 150)

            if let draft {
                editFields(for: draft)
            } else {
                HStack {
                    Button("Новый тег…") { draft = DocumentTag(name: "", color: .blue) }
                    Spacer()
                    Button("Готово") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 420, height: 340)
        .alert("Удалить тег «\(removal?.name ?? "")»?",
               isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { tag in
            Button("Удалить тег", role: .destructive) {
                state.updateDocumentTags { $0.remove(tag.id) }
                draft = nil
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Тег будет снят со всех файлов и папок.")
        }
    }

    private func editFields(for tag: DocumentTag) -> some View {
        let existing = state.documentTags.definitions.first { $0.id == tag.id }
        let isNew = existing == nil
        let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSave = state.documentTags.allowsName(name, except: tag.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Название тега", text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 }))
                    .textFieldStyle(.roundedBorder)
                Picker("Цвет", selection: Binding(get: { draft?.color ?? .blue }, set: { draft?.color = $0 })) {
                    ForEach(DocumentTagColor.allCases) { color in
                        Label { Text(color.title) } icon: { Image(systemName: "circle.fill").foregroundStyle(color.color) }
                            .tag(color)
                    }
                }
                .labelsHidden()
                TagDot(color: tag.color)
            }
            if !name.isEmpty && !canSave {
                Text("Тег с таким названием уже есть.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let existing {
                    Button("Удалить тег…", role: .destructive) { removal = existing }
                }
                Spacer()
                Button("Отмена") { draft = nil }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Создать и назначить" : "Сохранить") {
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
