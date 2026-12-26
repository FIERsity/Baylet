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
        hasShadow = false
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

final class FileIcon: NSView {
    private let content = NSImageView()
    private var request: QLThumbnailGenerator.Request?
    private var side: CGFloat
    private var photo = false

    init(preview: FilePreview?, side: CGFloat) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        content.frame = bounds
        content.imageScaling = .scaleProportionallyUpOrDown
        addSubview(content)
        setAccessibilityElement(false)
        guard let preview else {
            content.image = symbol("doc", "文件")
            content.contentTintColor = .tertiaryLabelColor
            return
        }
        guard let url = preview.facts.url else {
            content.image = symbol("questionmark.folder", "原件不可用")
            content.contentTintColor = .secondaryLabelColor
            return
        }
        if let image = preview.facts.icon { content.image = NSImage(cgImage: image, size: .zero) }
        guard preview.facts.thumbnail else { return }
        if let thumbnail = preview.thumbnail {
            showPhoto(NSImage(cgImage: thumbnail, size: .zero))
            return
        }
        let job = QLThumbnailGenerator.Request(fileAt: url, size: NSSize(width: 54, height: 54),
                                              scale: NSScreen.main?.backingScaleFactor ?? 2,
                                              representationTypes: .thumbnail)
        request = job
        QLThumbnailGenerator.shared.generateBestRepresentation(for: job) { [weak self, weak preview] result, _ in
            let image = result?.cgImage
            DispatchQueue.main.async {
                guard let self else { return }
                self.request = nil
                if let image {
                    preview?.thumbnail = image
                    self.showPhoto(NSImage(cgImage: image, size: .zero))
                }
            }
        }
    }

    func resize(to size: CGFloat) {
        guard size != side else { return }
        side = size
        frame.size = NSSize(width: size, height: size)
        if photo, let image = content.image { showPhoto(image) }
        else { content.frame = bounds }
    }

    private func showPhoto(_ image: NSImage) {
        photo = true
        let largest = max(image.size.width, image.size.height)
        guard largest > 0 else { return }
        let size = NSSize(width: ceil(image.size.width * side / largest),
                          height: ceil(image.size.height * side / largest))
        content.frame = NSRect(x: floor((side - size.width)/2), y: floor((side - size.height)/2),
                               width: size.width, height: size.height)
        content.image = image
        wantsLayer = true
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = side < 40 ? 1 : 2.5
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.layer?.cornerRadius = side < 40 ? 2 : 3.5
        content.layer?.borderWidth = side < 40 ? 1 : 2
        content.layer?.borderColor = NSColor.white.withAlphaComponent(0.94).cgColor
    }

    isolated deinit { if let request { QLThumbnailGenerator.shared.cancel(request) } }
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
    var move: ((NSPoint) -> Void)?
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

    func resetDrag() { clear(nil) }

    private func negotiate(_ sender: NSDraggingInfo) -> NSDragOperation {
        let result = operation(sender)
        guard result == .copy else {
            clear(sender.draggingSequenceNumber)
            return []
        }
        let point = sender.draggingDestinationWindow?.convertPoint(toScreen: sender.draggingLocation)
        if activeSequence != sender.draggingSequenceNumber {
            activeSequence = sender.draggingSequenceNumber
            enter?(point ?? NSEvent.mouseLocation)
        } else {
            move?(point ?? NSEvent.mouseLocation)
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
