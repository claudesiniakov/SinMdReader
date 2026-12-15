import Foundation

struct Note: Identifiable {
    let id: URL

    var title: String { id.deletingPathExtension().lastPathComponent }
}

struct NotesStore {
    let directory: URL

    var root: URL { directory.resolvingSymlinksInPath() }

    func contains(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "md" else { return false }
        let root = self.root
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        return Files.contains(parent, in: root) &&
            Files.contains(url.resolvingSymlinksInPath().deletingLastPathComponent(), in: root)
    }

    func containsFolder(_ url: URL) -> Bool {
        let folder = url.resolvingSymlinksInPath()
        return folder.path != root.path && Files.contains(folder, in: root)
    }

    func tree(order: [String] = []) throws -> FileNode {
        let positions = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        return try scan(root, positions: positions)
    }

    private func scan(_ folder: URL, positions: [String: Int]) throws -> FileNode {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var children: [FileNode] = []
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
            for url in entries {
                guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    children.append(try scan(url, positions: positions))
                } else if values.isRegularFile == true, url.pathExtension.lowercased() == "md" {
                    let note = Note(id: url.resolvingSymlinksInPath())
                    children.append(FileNode(id: note.id, name: note.title, isDirectory: false, children: nil))
                }
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            // The library or a folder may not exist yet.
        }
        children.sort {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            let left = positions[$0.id.path] ?? Int.max
            let right = positions[$1.id.path] ?? Int.max
            if left != right { return left < right }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return FileNode(id: URL(fileURLWithPath: folder.path, isDirectory: true),
                        name: folder.lastPathComponent, isDirectory: true, children: children)
    }

    func create(in parent: URL? = nil) throws -> Note {
        let folder = try creationParent(parent)
        var number = 1
        while true {
            let title = number == 1 ? L10n.text("Новая заметка") : L10n.text("Новая заметка \(number)")
            let url = fileURL(title: title, in: folder)
            do {
                try Data().write(to: url, options: .withoutOverwriting)
                return Note(id: url.resolvingSymlinksInPath())
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                number += 1
            }
        }
    }

    func rename(_ note: Note, to newTitle: String) throws -> Note {
        guard contains(note.id) else { throw CocoaError(.fileWriteNoPermission) }
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.hasPrefix("."), !title.contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let destination = fileURL(title: title, in: note.id.deletingLastPathComponent())
        return Note(id: try relocate(note.id, to: destination))
    }

    func move(_ note: Note, into folder: URL) throws -> Note {
        guard contains(note.id) else { throw CocoaError(.fileWriteNoPermission) }
        let destination = try validatedFolder(folder).appendingPathComponent(note.id.lastPathComponent, isDirectory: false)
        return Note(id: try relocate(note.id, to: destination))
    }

    func createFolder(_ name: String, in parent: URL? = nil) throws -> URL {
        guard Files.isVisibleFolderName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        let folder = try creationParent(parent).appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder.resolvingSymlinksInPath()
    }

    func renameFolder(_ folder: URL, to name: String) throws -> URL {
        guard Files.isVisibleFolderName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        let source = try validatedFolder(folder)
        guard source.path != root.path else { throw CocoaError(.fileWriteNoPermission) }
        let destination = source.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        return try relocate(source, to: destination)
    }

    private func creationParent(_ parent: URL?) throws -> URL {
        if let parent { return try validatedFolder(parent) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return root
    }

    private func validatedFolder(_ url: URL) throws -> URL {
        let folder = url.resolvingSymlinksInPath()
        guard Files.contains(folder, in: root) else { throw CocoaError(.fileWriteNoPermission) }
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else { throw CocoaError(.fileNoSuchFile) }
        return folder
    }

    private func relocate(_ source: URL, to destination: URL) throws -> URL {
        if destination.path != source.path {
            try FileManager.default.moveItem(at: source, to: destination)
        }
        return destination.resolvingSymlinksInPath()
    }

    private func fileURL(title: String, in folder: URL) -> URL {
        folder.appendingPathComponent(title, isDirectory: false).appendingPathExtension("md")
    }
}
