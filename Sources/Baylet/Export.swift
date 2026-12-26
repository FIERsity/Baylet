import AppKit
import ShelfCore

/// Resolve an entire selection before handing anything to another application.
/// Missing files must never silently turn "drag all" into a partial export.
struct ExportBatch {
    let ids: Set<UUID>
    let files: [URL]

    init?(_ entries: [Entry]) {
        guard !entries.isEmpty else { return nil }
        var resolved: [URL] = []
        var paths = Set<String>()
        for entry in entries {
            guard let url = entry.resolve() else { return nil }
            if paths.insert(url.path).inserted { resolved.append(url) }
        }
        files = resolved
        ids = Set(entries.map(\.id))
    }
}

/// The small stack in the title bar is the handle for the whole shelf.
final class StackHandle: NSView, NSDraggingSource {
    weak var owner: ShelfPanel?
    private let icon = NSImageView()
    private let title = caption("暂存区", size: 15, weight: .semibold)
    private let total = caption("", size: 13, weight: .medium, color: .secondaryLabelColor)
    private var start: NSPoint?
    private var track: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        icon.image = symbol("square.stack.3d.up", "全部文件")
        icon.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        icon.frame = NSRect(x: 7, y: 6, width: 21, height: 21)
        title.frame = NSRect(x: 34, y: 6, width: 50, height: 21)
        total.frame = NSRect(x: 85, y: 6, width: 48, height: 20)
        [icon, title, total].forEach { addSubview($0) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("点按全选，拖动可带出全部文件")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let track { removeTrackingArea(track) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        track = area
    }

    func update(count: Int) {
        total.stringValue = count > 999 ? "999+" : String(count)
        toolTip = count == 0 ? nil : "点按全选，拖动带出全部 \(count) 项"
        setAccessibilityLabel(count == 0 ? "暂存区为空" : "暂存区，\(count) 项，全选")
        layer?.backgroundColor = nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func accessibilityPerformPress() -> Bool { owner?.selectAllFiles(); return true }
    override func mouseEntered(with event: NSEvent) {
        if owner?.entries.isEmpty == false { layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor }
    }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        if start != nil { owner?.selectAllFiles() }
        start = nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start, let owner, !owner.entries.isEmpty, !owner.isExporting else { return }
        let point = event.locationInWindow
        guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
        self.start = nil
        guard let batch = ExportBatch(owner.entries) else {
            owner.indicateMissing()
            return
        }
        let location = convert(point, from: nil)
        let items = batch.files.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let offset = CGFloat(min(index, 2)) * 5
            let rect = NSRect(x: location.x - 22 + offset, y: location.y - 22 + offset, width: 44, height: 44)
            item.setDraggingFrame(rect, contents: icon)
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
        session.animatesToStartingPositionsOnCancelOrFail = true
        owner.beginExport(batch.ids)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        owner?.finishExport(operation)
    }
}
