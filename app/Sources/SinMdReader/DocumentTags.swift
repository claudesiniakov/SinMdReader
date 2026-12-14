import Foundation

enum DocumentTagColor: String, Codable, CaseIterable, Hashable, Identifiable {
    case red, orange, yellow, green, teal, blue, purple, gray

    var id: Self { self }
}

struct DocumentTag: Identifiable, Codable {
    var id = UUID()
    var name: String
    var color: DocumentTagColor
}

struct DocumentTagTarget: Identifiable {
    enum Kind { case file, folder, note }

    let url: URL
    var kind: Kind = .file
    var id: URL { url }
}

struct DocumentTagMatch: Identifiable {
    let tag: DocumentTag
    let isDirect: Bool
    let folders: [URL]

    var id: UUID { tag.id }
}

struct DocumentTags: Codable {
    private(set) var definitions: [DocumentTag] = []
    private var assignments: [String: Set<UUID>] = [:]

    static func path(for url: URL) -> String {
        let url = url.standardizedFileURL
        guard url.path != "/" else { return "/" }
        let parentPath = (url.path as NSString).deletingLastPathComponent
        let parent = URL(fileURLWithPath: parentPath.isEmpty ? "/" : parentPath, isDirectory: true)
        return parent.resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).path
    }

    func directIDs(at url: URL) -> Set<UUID> {
        assignments[Self.path(for: url)] ?? []
    }

    private func ancestorFolders(of path: String) -> [URL] {
        var path = path
        var folders: [URL] = []
        while !path.isEmpty && path != "/" {
            path = (path as NSString).deletingLastPathComponent
            folders.append(URL(fileURLWithPath: path.isEmpty ? "/" : path, isDirectory: true))
        }
        return folders
    }

    func matches(at url: URL, inheriting: Bool = true) -> [DocumentTagMatch] {
        guard !assignments.isEmpty else { return [] }
        let path = Self.path(for: url)
        let direct = assignments[path] ?? []
        let folders = inheriting ? ancestorFolders(of: path).filter { assignments[$0.path] != nil } : []
        return definitions.compactMap { tag in
            let sources = folders.filter { assignments[$0.path]?.contains(tag.id) == true }
            guard direct.contains(tag.id) || !sources.isEmpty else { return nil }
            return DocumentTagMatch(tag: tag, isDirect: direct.contains(tag.id), folders: sources)
        }
    }

    func filteredTree(_ root: FileNode, query: String, ids: Set<UUID>) -> FileNode? {
        guard !ids.isEmpty else { return root.matchingFileNames(query) }
        let inherited = ancestorFolders(of: Self.path(for: root.id)).contains {
            assignments[$0.path]?.isDisjoint(with: ids) == false
        }
        return root.matchingFileNames(query, accepts: { !directIDs(at: $0).isDisjoint(with: ids) },
                                      inherited: inherited)
    }

    func allowsName(_ name: String, except id: UUID? = nil) -> Bool {
        !name.isEmpty && !definitions.contains {
            $0.id != id && $0.name.compare(name, options: [.caseInsensitive], locale: .current) == .orderedSame
        }
    }

    mutating func save(_ tag: DocumentTag) {
        if let index = definitions.firstIndex(where: { $0.id == tag.id }) {
            definitions[index] = tag
        } else {
            definitions.append(tag)
        }
    }

    mutating func set(_ id: UUID, on url: URL, assigned: Bool) {
        let path = Self.path(for: url)
        var ids = assignments[path] ?? []
        if assigned { ids.insert(id) }
        else { ids.remove(id) }
        assignments[path] = ids.isEmpty ? nil : ids
    }

    mutating func remove(_ id: UUID) {
        definitions.removeAll { $0.id == id }
        for (path, ids) in assignments where ids.contains(id) {
            let remaining = ids.subtracting([id])
            assignments[path] = remaining.isEmpty ? nil : remaining
        }
    }

    mutating func removeAssignments(at url: URL) {
        assignments[Self.path(for: url)] = nil
    }

    mutating func removeAssignments(in folder: URL) {
        let folder = URL(fileURLWithPath: Self.path(for: folder), isDirectory: true)
        assignments = assignments.filter { !Files.contains(URL(fileURLWithPath: $0.key), in: folder) }
    }

    mutating func relocate(from source: String, to destination: String) {
        let source = URL(fileURLWithPath: source)
        let destination = URL(fileURLWithPath: destination)
        for (path, ids) in assignments {
            let url = URL(fileURLWithPath: path)
            guard Files.contains(url, in: source) else { continue }
            let newPath = Files.relocating(url, from: source, to: destination).path
            guard path != newPath else { continue }
            assignments[path] = nil
            assignments[newPath, default: []].formUnion(ids)
        }
    }
}
