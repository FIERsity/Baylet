import Foundation

/// Regular URL bookmarks for the local, non-sandboxed build. Never edit originals.
public struct Entry: Identifiable, Codable, Equatable {
    public let id: UUID
    public let lastURL: URL
    private let bookmark: Data

    fileprivate init(url: URL, id: UUID = UUID()) throws {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        self.id = id
        lastURL = url.standardizedFileURL
        bookmark = try lastURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    public func resolve() -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.standardizedFileURL
    }

    fileprivate func refreshed() -> Self {
        guard let url = resolve(), url != lastURL else { return self }
        return (try? Self(url: url, id: id)) ?? self
    }
}

public final class Shelf {
    private let file: URL
    public private(set) var entries: [Entry]

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        file = directory.appendingPathComponent("shelf-v1.json")
        do {
            let saved = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
            guard Set(saved.map(\.id)).count == saved.count else { throw CocoaError(.fileReadCorruptFile) }
            entries = saved
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            entries = []
        }
    }

    /// Commit the entire drop or leave both memory and the previous index unchanged.
    public func add(_ urls: [URL]) throws {
        guard !urls.isEmpty else { return }
        let existing = entries.map { $0.refreshed() }
        var seen = Set<URL>()
        var front: [Entry] = []
        for url in urls {
            guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
            let key = url.standardizedFileURL
            guard seen.insert(key).inserted else { continue }
            let id = existing.first { $0.lastURL == key }?.id ?? UUID()
            front.append(try Entry(url: key, id: id))
        }
        try commit(front + existing.filter { !seen.contains($0.lastURL) })
    }

    public func remove(_ ids: Set<UUID>) throws { try commit(entries.filter { !ids.contains($0.id) }) }
    public func refresh() throws { try commit(entries.map { $0.refreshed() }) }

    private func commit(_ next: [Entry]) throws {
        guard next != entries else { return }
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        entries = next
    }
}
