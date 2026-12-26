import Foundation

/// Show only enough of the enclosing folders to tell identically named items apart.
/// This runs on stored paths, without resolving every bookmark during layout.
public enum FolderHints {
    public static func forEntries(_ entries: [Entry]) -> [UUID: String] {
        var hints: [UUID: String] = [:]
        for group in Dictionary(grouping: entries, by: { $0.lastURL.lastPathComponent }).values where group.count > 1 {
            let folders = group.map { ($0.id, $0.lastURL.deletingLastPathComponent().pathComponents) }
            var unresolved = folders
            var length = 1
            while !unresolved.isEmpty {
                let matches = Dictionary(grouping: unresolved) { Array($0.1.suffix(length)) }
                unresolved.removeAll(keepingCapacity: true)
                for (components, items) in matches {
                    if items.count == 1 || components.count < length {
                        let path = components.joined(separator: " › ")
                        items.forEach { hints[$0.0] = path }
                    } else {
                        unresolved.append(contentsOf: items)
                    }
                }
                length += 1
            }
        }
        return hints
    }
}
