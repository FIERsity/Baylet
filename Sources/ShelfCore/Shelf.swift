import Foundation

/// The index contains only bookmarks. The shelf never writes to the source URLs.
public struct Entry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let lastURL: URL
    private let bookmark: Data

    static func isLocal(_ url: URL) -> Bool {
        url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost")
    }

    fileprivate init(url: URL, id: UUID = UUID()) throws {
        guard Self.isLocal(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileReadNoSuchFile) }
        self.id = id
        lastURL = url.standardizedFileURL
        bookmark = try lastURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    public func resolve() -> URL? {
        var stale = false
        return resolve(stale: &stale)
    }

    private func resolve(stale: inout Bool) -> URL? {
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              Self.isLocal(url), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.standardizedFileURL
    }

    fileprivate func refreshed() -> Self {
        var stale = false
        guard let url = resolve(stale: &stale), stale || url != lastURL else { return self }
        return (try? Self(url: url, id: id)) ?? self
    }
}

public final class Shelf {
    private let file: URL
    public private(set) var entries: [Entry]
    private var removed: [(offset: Int, element: Entry)] = []
    public var canUndoRemoval: Bool { !removed.isEmpty }

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        file = directory.appendingPathComponent("shelf-v1.json")
        do {
            let saved = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
            guard Set(saved.map(\.id)).count == saved.count,
                  saved.allSatisfy({ Entry.isLocal($0.lastURL) }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            entries = saved
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            entries = []
        }
    }

    /// Preserve incoming order. Decode late-bound file providers only once per
    /// incoming URL. No existing bookmarks need to be resolved in the drag loop.
    @discardableResult
    public func add(_ urls: [URL]) throws -> [UUID] {
        guard !urls.isEmpty else { return [] }
        let idsByPath = Dictionary(entries.map { ($0.lastURL.path, $0.id) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var front: [Entry] = []
        for url in urls {
            guard Entry.isLocal(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
            let key = url.standardizedFileURL
            guard seen.insert(key.path).inserted else { continue }
            front.append(try Entry(url: key, id: idsByPath[key.path] ?? UUID()))
        }
        try commit(front + entries.filter { !seen.contains($0.lastURL.path) })
        removed.removeAll { seen.contains($0.element.lastURL.path) }
        return front.map(\.id)
    }

    public func remove(_ ids: Set<UUID>) throws {
        let matches = entries.enumerated().filter { ids.contains($0.element.id) }
        guard !matches.isEmpty else { return }
        try commit(entries.filter { !ids.contains($0.id) })
        // Only the most recent removal is undoable. Do not persist cleared data.
        removed = matches
    }

    @discardableResult
    public func undoRemoval() throws -> Set<UUID> {
        guard canUndoRemoval else { return [] }
        var paths = Set(entries.map(\.lastURL.path))
        var result = entries
        var restored = Set<UUID>()
        for (offset, old) in removed {
            let entry = old.refreshed()
            guard paths.insert(entry.lastURL.path).inserted else { continue }
            result.insert(entry, at: min(offset, result.count))
            restored.insert(entry.id)
        }
        try commit(result)
        removed.removeAll()
        return restored
    }

    /// Explicit user repair. Keep the original row identity; avoid creating
    /// two references when the chosen replacement is already on the shelf.
    public func relink(_ id: UUID, to url: URL) throws {
        guard entries.contains(where: { $0.id == id }) else { throw CocoaError(.fileReadNoSuchFile) }
        let replacement = try Entry(url: url, id: id)
        let updated = entries.compactMap { item -> Entry? in
            if item.id == id { return replacement }
            return item.lastURL.path == replacement.lastURL.path ? nil : item
        }
        try commit(updated)
        removed.removeAll { $0.element.lastURL.path == replacement.lastURL.path }
    }

    /// Can run on a worker queue. The snapshot check prevents a stale result
    /// from undoing a simultaneous drop or a clear operation.
    public static func refreshedEntries(_ snapshot: [Entry]) -> [Entry] {
        var seen = Set<String>()
        return snapshot.compactMap { record -> Entry? in
            let current = record.refreshed()
            guard seen.insert(current.lastURL.path).inserted else { return nil }
            return current
        }
    }

    @discardableResult
    public func applyRefresh(_ next: [Entry], replacing snapshot: [Entry]) throws -> Bool {
        guard entries == snapshot, next != entries else { return false }
        try commit(next)
        return true
    }

    public func refresh() throws {
        try applyRefresh(Self.refreshedEntries(entries), replacing: entries)
    }

    private func commit(_ next: [Entry]) throws {
        guard next != entries else { return }
        try JSONEncoder().encode(next).write(to: file, options: .atomic)
        entries = next
    }
}
