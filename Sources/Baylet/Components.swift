import AppKit
import QuickLookThumbnailing
import ShelfCore

@MainActor
func symbol(_ name: String, _ label: String) -> NSImage {
    NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage(size: NSSize(width: 16, height: 16))
}

@MainActor
func caption(_ string: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
             color: NSColor = .labelColor) -> NSTextField {
    let field = NSTextField(labelWithString: string)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.maximumNumberOfLines = 1
    field.lineBreakMode = .byTruncatingMiddle
    field.isSelectable = false
    return field
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

class FloatingPanel: NSPanel {
    init(keys: Bool = false) {
        acceptsKeys = keys
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = keys
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        animationBehavior = .none
        isMovable = false
        isExcludedFromWindowsMenu = true
    }
    private let acceptsKeys: Bool
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }
}

final class FileIcon: NSImageView {
    private var request: QLThumbnailGenerator.Request?

    init(url: URL?, side: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        imageScaling = .scaleProportionallyUpOrDown
        guard let url else {
            image = symbol("questionmark.folder", "原件不可用")
            return
        }
        image = NSWorkspace.shared.icon(forFile: url.path)
        guard !url.hasDirectoryPath else { return }
        let job = QLThumbnailGenerator.Request(fileAt: url, size: frame.size,
                                              scale: NSScreen.main?.backingScaleFactor ?? 2,
                                              representationTypes: .thumbnail)
        request = job
        QLThumbnailGenerator.shared.generateBestRepresentation(for: job) { [weak self] result, _ in
            DispatchQueue.main.async {
                guard let self, let result else { return }
                self.image = result.nsImage
                self.request = nil
            }
        }
    }
    deinit { if let request { QLThumbnailGenerator.shared.cancel(request) } }
    required init?(coder: NSCoder) { fatalError() }
}

@MainActor
enum Files {
    static func read(_ board: NSPasteboard) -> [URL] {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (urls as? [URL] ?? []).filter(\.isFileURL)
    }
}

/// Only negotiate a copy for Finder-style file URLs. Never ask a source to delete its file.
class DropSurface: FlippedView {
    var enter: ((NSPoint) -> Void)?
    var leave: (() -> Void)?
    var receive: (([URL]) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    private var activeSequence: Int?

    private func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil,
              sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.availableType(from: [.fileURL]) != nil else { return [] }
        return .copy
    }

    private func clear(_ sequence: Int?) {
        guard activeSequence != nil, sequence == nil || activeSequence == sequence else { return }
        activeSequence = nil
        leave?()
    }

    private func negotiate(_ sender: NSDraggingInfo) -> NSDragOperation {
        let result = operation(sender)
        guard result == .copy else {
            clear(sender.draggingSequenceNumber)
            return []
        }
        if activeSequence != sender.draggingSequenceNumber {
            activeSequence = sender.draggingSequenceNumber
            let point = sender.draggingDestinationWindow?.convertPoint(toScreen: sender.draggingLocation)
            enter?(point ?? NSEvent.mouseLocation)
        }
        return .copy
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { negotiate(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { negotiate(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { clear(sender?.draggingSequenceNumber) }
    override func draggingEnded(_ sender: NSDraggingInfo) { clear(sender.draggingSequenceNumber) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { operation(sender) == .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clear(sender.draggingSequenceNumber) }
        guard operation(sender) == .copy else { return false }
        return importFiles(sender.draggingPasteboard)
    }

    func importFiles(_ board: NSPasteboard) -> Bool {
        let urls = Files.read(board)
        guard !urls.isEmpty else { return false }
        return receive?(urls) ?? false
    }
}
