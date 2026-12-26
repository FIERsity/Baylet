import Foundation

/// The index contains only bookmarks. The shelf never writes to the source URLs.
public struct Entry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let lastURL: URL
    private let bookmark: Data
    // Absent on 0.1 and 0.2 records. Upgrade those on the next successful resolution.
    private let localOnly: Bool?

    static func isLocal(_ url: URL) -> Bool {
        url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost")
    }

    fileprivate init(url: URL, id: UUID = UUID()) throws {
        guard Self.isLocal(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileReadNoSuchFile) }
        self.id = id
        lastURL = url.standardizedFileURL
        // Persistent local metadata and interprocess drag URLs have different
        // lifetimes. Do not put transferable ephemeral extensions in the index.
        bookmark = try lastURL.bookmarkData(options: [.withoutImplicitSecurityScope],
                                            includingResourceValuesForKeys: nil, relativeTo: nil)
        localOnly = true
    }

    public func resolve() -> URL? {
        var stale = false
        return resolve(stale: &stale)
    }

    private func resolve(stale: inout Bool) -> URL? {
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting, .withoutImplicitStartAccessing],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              Self.isLocal(url), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.standardizedFileURL
    }

    fileprivate func refreshed() -> Self {
        var stale = false
        guard let url = resolve(stale: &stale), localOnly != true || stale || url != lastURL else { return self }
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

    /// Preserve the order of incoming URLs. Revalidate only matching paths
    /// here in case a new file now occupies a renamed original's old location.
    @discardableResult
    public func add(_ urls: [URL]) throws -> [UUID] {
        guard !urls.isEmpty else { return [] }
        var incoming = Set<String>()
        let ordered = try urls.compactMap { url -> URL? in
            guard Entry.isLocal(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
            let key = url.standardizedFileURL
            return incoming.insert(key.path).inserted ? key : nil
        }
        let existing = entries.map { item in
            incoming.contains(item.lastURL.path) ? item.refreshed() : item
        }
        let idsByPath = Dictionary(existing.map { ($0.lastURL.path, $0.id) }, uniquingKeysWith: { first, _ in first })
        let front = try ordered.map { key in try Entry(url: key, id: idsByPath[key.path] ?? UUID()) }
        try commit(front + existing.filter { !incoming.contains($0.lastURL.path) })
        removed.removeAll { incoming.contains($0.element.lastURL.path) }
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

    /// The shelf stays usable during a copy. Only switch the original entry
    /// if the user has not removed it or relinked it in the meantime.
    @discardableResult
    public func adoptCopy(_ id: UUID, from source: URL, at copy: URL) throws -> Bool {
        guard let item = entries.first(where: { $0.id == id }),
              item.resolve()?.standardizedFileURL.path == source.standardizedFileURL.path,
              copy.standardizedFileURL.path != source.standardizedFileURL.path,
              !entries.contains(where: { $0.id != id && $0.lastURL.path == copy.standardizedFileURL.path })
        else { return false }
        try relink(id, to: copy)
        return true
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
