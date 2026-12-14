import Foundation

struct FileNode: Identifiable, Hashable {
    let id: URL
    let name: String
    let isDirectory: Bool
    var children: [FileNode]?

    var folders: [FileNode] {
        guard isDirectory else { return [] }
        return [self] + (children ?? []).flatMap(\.folders)
    }

    struct VisibleRow: Identifiable {
        let node: FileNode
        let depth: Int
        var id: URL { node.id }
    }

    func visibleRows(isExpanded: (FileNode, Int) -> Bool) -> [VisibleRow] {
        var rows: [VisibleRow] = []
        func append(_ node: FileNode, depth: Int) {
            rows.append(VisibleRow(node: node, depth: depth))
            if node.isDirectory && isExpanded(node, depth) {
                for child in node.children ?? [] { append(child, depth: depth + 1) }
            }
        }
        append(self, depth: 0)
        return rows
    }

    func fileBranch(to file: URL) -> [URL]? {
        if !isDirectory {
            return id.standardizedFileURL.path == file.standardizedFileURL.path ? [id] : nil
        }
        guard Files.contains(file, in: id),
              let branch = children?.lazy.compactMap({ $0.fileBranch(to: file) }).first else { return nil }
        return [id] + branch
    }

    func matchingFileNames(_ query: String, accepts: ((URL) -> Bool)? = nil, inherited: Bool = false) -> Self? {
        guard !query.isEmpty || accepts != nil else { return self }
        let accepted = inherited || (accepts?(id) ?? true)
        guard isDirectory else {
            return accepted && (query.isEmpty || name.localizedStandardContains(query)) ? self : nil
        }
        let matches = (children ?? []).compactMap {
            $0.matchingFileNames(query, accepts: accepts, inherited: accepted)
        }
        guard !matches.isEmpty || (query.isEmpty && accepted) else { return nil }
        var folder = self
        folder.children = matches
        return folder
    }
}

struct Project: Identifiable, Hashable {
    let id: URL
    var root: FileNode
}

struct SidebarFolders: Codable {
    var projects: [URL] = []
    var archive: [URL] = []
    var expansion: [String: Bool] = [:]
}

enum Files {
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "txt"]
    private static let skip: Set<String> = ["node_modules", ".git", ".build", "dist", "Pods"]

    static func isMarkdown(_ url: URL) -> Bool {
        markdownExtensions.contains(url.pathExtension.lowercased())
    }

    static func isVisibleFolderName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !skip.contains(name)
            && !name.contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" })
    }

    /// The folder tree includes empty directories so they can be managed in the sidebar.
    static func scan(_ url: URL, depth: Int = 0) -> FileNode {
        var children: [FileNode] = []
        if depth < 8, let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                if skip.contains(entry.lastPathComponent) { continue }
                guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { continue }
                if values.isDirectory == true {
                    if values.isSymbolicLink != true { children.append(scan(entry, depth: depth + 1)) }
                } else if isMarkdown(entry) {
                    children.append(FileNode(id: entry, name: entry.lastPathComponent, isDirectory: false, children: nil))
                }
            }
        }
        children.sort { a, b in
            a.isDirectory != b.isDirectory ? a.isDirectory
                : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        return FileNode(id: url, name: url.lastPathComponent, isDirectory: true, children: children)
    }

    static func project(at url: URL) -> Project {
        Project(id: url, root: scan(url))
    }

    static func contains(_ url: URL, in folder: URL) -> Bool {
        url.standardizedFileURL.pathComponents.starts(with: folder.standardizedFileURL.pathComponents)
    }

    static func relocating(_ url: URL, from folder: URL, to destination: URL) -> URL {
        guard contains(url, in: folder) else { return url }
        let relative = url.standardizedFileURL.pathComponents.dropFirst(folder.standardizedFileURL.pathComponents.count)
        return relative.enumerated().reduce(destination) { base, entry in
            base.appendingPathComponent(entry.element, isDirectory: entry.offset < relative.count - 1 || url.hasDirectoryPath)
        }
    }

    static func firstFile(in node: FileNode) -> URL? {
        let children = node.children ?? []
        if let readme = children.first(where: { !$0.isDirectory && $0.name.lowercased().hasPrefix("readme") }) {
            return readme.id
        }
        if let file = children.first(where: { !$0.isDirectory }) { return file.id }
        for child in children where child.isDirectory {
            if let found = firstFile(in: child) { return found }
        }
        return nil
    }
}
