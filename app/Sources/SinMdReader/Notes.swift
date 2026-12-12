import Foundation

struct Note: Identifiable {
    let id: URL

    var title: String { id.deletingPathExtension().lastPathComponent }
}

struct NotesStore {
    let directory: URL

    func contains(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "md" &&
            url.deletingLastPathComponent().resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path
    }

    func list() throws -> [Note] {
        do {
            let entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
            return entries.compactMap { url -> Note? in
                guard contains(url), let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                return Note(id: url.resolvingSymlinksInPath())
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
    }

    func create() throws -> Note {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var number = 1
        while true {
            let title = number == 1 ? "Новая заметка" : "Новая заметка \(number)"
            let url = fileURL(title: title)
            do {
                try Data().write(to: url, options: .withoutOverwriting)
                return Note(id: url.resolvingSymlinksInPath())
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                number += 1
            }
        }
    }

    func rename(_ note: Note, to newTitle: String) throws -> Note {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.hasPrefix("."), !title.contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let destination = fileURL(title: title)
        if destination.path != note.id.path {
            try FileManager.default.moveItem(at: note.id, to: destination)
        }
        return Note(id: destination.resolvingSymlinksInPath())
    }

    private func fileURL(title: String) -> URL {
        directory.appendingPathComponent(title, isDirectory: false).appendingPathExtension("md")
    }
}
