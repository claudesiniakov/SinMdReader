import Foundation

struct FileNode: Identifiable, Hashable {
    let id: URL
    let name: String
    let isDirectory: Bool
    var children: [FileNode]?
}

struct Project: Identifiable, Hashable {
    let id: URL
    let name: String
    var root: FileNode
}

enum Files {
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "txt"]
    private static let skip: Set<String> = ["node_modules", ".git", ".build", "dist", "Pods"]

    static func isMarkdown(_ url: URL) -> Bool {
        markdownExtensions.contains(url.pathExtension.lowercased())
    }

    /// The folder's Markdown files as a tree; folders with none are left out.
    static func scan(_ url: URL, depth: Int = 0) -> FileNode {
        var children: [FileNode] = []
        if depth < 8, let entries = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                if skip.contains(entry.lastPathComponent) { continue }
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    let node = scan(entry, depth: depth + 1)
                    if !(node.children ?? []).isEmpty { children.append(node) }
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
        Project(id: url, name: url.lastPathComponent, root: scan(url))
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
