import AppKit
import ShelfCore
import UniformTypeIdentifiers

/// Presentation only. File operations must resolve the current bookmark again.
struct FileFacts: Sendable {
    let url: URL?
    let detail: String
    let icon: CGImage?
    let modified: Date?
    let thumbnail: Bool
}

/// Limit the number of simultaneous filesystem / icon lookups during scrolling.
/// An item that scrolls out before its turn never starts a new operation.
actor FileInspector {
    static let shared = FileInspector()

    func read(_ entry: Entry) -> FileFacts? {
        guard !Task.isCancelled else { return nil }
        guard let url = entry.resolve() else {
            return FileFacts(url: nil, detail: "原件不可用", icon: nil, modified: nil, thumbnail: false)
        }
        let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isPackageKey, .contentModificationDateKey])
        let detail: String
        if info?.isPackage == true { detail = "包" }
        else if info?.isDirectory == true { detail = "文件夹" }
        else if let bytes = info?.fileSize {
            detail = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        } else { detail = "" }
        guard !Task.isCancelled else { return nil }
        var box = CGRect(x: 0, y: 0, width: 128, height: 128)
        let icon = NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &box, context: nil, hints: nil)
        let media = info?.isDirectory != true && UTType(filenameExtension: url.pathExtension).map {
            $0.conforms(to: .image) || $0.conforms(to: .movie)
        } == true
        return FileFacts(url: url, detail: detail, icon: icon, modified: info?.contentModificationDate, thumbnail: media)
    }
}

@MainActor
final class FilePreview {
    let entry: Entry
    let facts: FileFacts
    var thumbnail: CGImage?
    private var checked = CACurrentMediaTime()

    init(_ entry: Entry, _ facts: FileFacts) {
        self.entry = entry
        self.facts = facts
    }

    var fresh: Bool { CACurrentMediaTime() - checked < 1.5 }

    func matches(_ next: FileFacts) -> Bool {
        guard next.url == facts.url, next.detail == facts.detail, next.modified == facts.modified,
              next.thumbnail == facts.thumbnail else { return false }
        checked = CACurrentMediaTime()
        return true
    }
}

@MainActor
final class PreviewCache {
    private let values = NSCache<NSUUID, FilePreview>()

    init() { values.countLimit = 80 }

    func preview(for entry: Entry) -> FilePreview? {
        guard let cached = values.object(forKey: entry.id as NSUUID), cached.entry == entry else { return nil }
        return cached
    }

    func load(_ entry: Entry) async -> FilePreview? {
        guard let facts = await FileInspector.shared.read(entry), !Task.isCancelled else { return nil }
        if let current = preview(for: entry), current.matches(facts) { return current }
        let preview = FilePreview(entry, facts)
        values.setObject(preview, forKey: entry.id as NSUUID)
        return preview
    }

    func remove(_ ids: Set<UUID>) {
        for id in ids { values.removeObject(forKey: id as NSUUID) }
    }
}
