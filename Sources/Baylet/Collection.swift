import AppKit
import ShelfCore

private final class CellSurface: FlippedView {
    var hovered = false { didSet { if oldValue != hovered { changed?() } } }
    var changed: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        changed?()
    }
}

final class ShelfCell: NSCollectionViewItem {
    static let reuse = NSUserInterfaceItemIdentifier("file")
    private let filename = caption("", weight: .medium)
    private let detail = caption("", size: 11.5, color: .secondaryLabelColor)
    private let hint = caption("", size: 11, color: .secondaryLabelColor)
    private var icon: FileIcon?
    private var available = true
    private var lookup: Task<Void, Never>?
    private var entry: Entry?
    private var shown: FilePreview?
    private var folder: String?
    private var grid = false
    private var cellSize: NSSize = .zero

    override func prepareForReuse() {
        super.prepareForReuse()
        lookup?.cancel()
        entry = nil
        shown = nil
        icon?.removeFromSuperview()
        icon = nil
        (view as? CellSurface)?.hovered = false
    }

    override func loadView() {
        let surface = CellSurface(frame: .zero)
        view = surface
        detail.alignment = .right
        surface.addSubview(filename)
        surface.addSubview(detail)
        surface.addSubview(hint)
        surface.changed = { [weak self] in self?.drawSelection() }
        view.wantsLayer = true
        view.layer?.cornerRadius = 9
        view.layer?.cornerCurve = .continuous
    }

    func configure(_ entry: Entry, folder: String?, grid: Bool, size: NSSize, cache: PreviewCache) {
        lookup?.cancel()
        self.entry = entry
        self.folder = folder
        self.grid = grid
        cellSize = size
        shown = cache.preview(for: entry)
        draw(entry, preview: shown)
        refresh(using: cache)
    }

    func retile(grid: Bool, size: NSSize) {
        guard entry != nil, self.grid != grid || cellSize != size else { return }
        self.grid = grid
        cellSize = size
        layoutLabels()
    }

    func refresh(using cache: PreviewCache) {
        guard let entry, shown?.fresh != true else { return }
        lookup?.cancel()
        lookup = Task { [weak self] in
            guard let preview = await cache.load(entry), !Task.isCancelled,
                  let self, self.entry == entry, self.shown !== preview else { return }
            self.shown = preview
            self.draw(entry, preview: preview)
        }
    }

    private func draw(_ entry: Entry, preview: FilePreview?) {
        let url = preview?.facts.url
        available = preview == nil || url != nil
        let file = url ?? entry.lastURL
        filename.stringValue = file.lastPathComponent
        detail.stringValue = preview?.facts.detail ?? ""
        icon?.removeFromSuperview()
        let image = FileIcon(preview: preview, side: iconSide)
        icon = image
        view.addSubview(image)
        view.toolTip = file.path + (available ? "" : "（原件不可用）")
        view.setAccessibilityLabel([filename.stringValue, folder, detail.stringValue].compactMap { $0 }.joined(separator: "，"))
        layoutLabels()
        drawSelection()
    }

    private var subline: String? { grid && !available ? "原件不可用" : folder }
    private var iconSide: CGFloat { grid ? (subline == nil ? 54 : 43) : 26 }

    private func layoutLabels() {
        let width = cellSize.width
        let second = subline
        let side = iconSide
        icon?.resize(to: side)
        filename.font = .systemFont(ofSize: grid ? 11.5 : 13, weight: .medium)
        filename.alignment = grid ? .center : .natural
        detail.isHidden = grid
        hint.isHidden = second == nil
        if grid {
            icon?.frame.origin = NSPoint(x: (width - side)/2, y: 5)
            filename.frame = NSRect(x: 3, y: second == nil ? 63 : 49, width: width - 6, height: 16)
            detail.frame = filename.frame
        } else {
            icon?.frame.origin = NSPoint(x: 8, y: 6)
            filename.frame = NSRect(x: 43, y: second == nil ? 10 : 2, width: width - 124, height: 19)
            detail.frame = NSRect(x: width - 79, y: 11, width: 70, height: 17)
        }
        hint.stringValue = second ?? ""
        if second != nil {
            hint.font = .systemFont(ofSize: grid ? 10.5 : 11)
            hint.frame = grid ? NSRect(x: 3, y: 65, width: width - 6, height: 15)
                              : NSRect(x: 43, y: 20, width: width - 124, height: 15)
            hint.alignment = filename.alignment
        } else { hint.frame = filename.frame }
    }

    override var isSelected: Bool { didSet { drawSelection() } }

    private func drawSelection() {
        guard isViewLoaded else { return }
        let hovered = (view as? CellSurface)?.hovered == true
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = isSelected ? NSColor.selectedContentBackgroundColor :
                NSColor.labelColor.withAlphaComponent(hovered ? 0.065 : 0)
            view.layer?.backgroundColor = fill.cgColor
        }
        filename.textColor = isSelected ? .white : (available ? .labelColor : .secondaryLabelColor)
        detail.textColor = isSelected ? .white : .secondaryLabelColor
        hint.textColor = detail.textColor
    }
}

final class FileCollection: NSCollectionView {
    weak var shelfPanel: ShelfPanel?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let index = indexPathForItem(at: convert(event.locationInWindow, from: nil)) {
            selectionIndexPaths = [index]
            shelfPanel?.openSelected()
            return
        }
        super.mouseDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let hit = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        if !selectionIndexPaths.contains(hit) { selectionIndexPaths = [hit] }
        return shelfPanel?.itemMenu()
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: shelfPanel?.preview()
        case 36, 76: shelfPanel?.openSelected()
        case 51, 117: shelfPanel?.removeSelected()
        default: super.keyDown(with: event)
        }
    }
}

extension ShelfPanel: NSCollectionViewDataSource, NSCollectionViewDelegate {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        entries.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: ShelfCell.reuse, for: indexPath) as! ShelfCell
        let entry = entries[indexPath.item]
        cell.configure(entry, folder: folderHints[entry.id], grid: isGrid, size: flow.itemSize, cache: previews)
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem,
                        forRepresentedObjectAt indexPath: IndexPath) {
        (item as? ShelfCell)?.retile(grid: isGrid, size: flow.itemSize)
    }

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>,
                        with event: NSEvent) -> Bool {
        guard !indexPaths.isEmpty else { return false }
        let items = indexPaths.compactMap { entries.indices.contains($0.item) ? entries[$0.item] : nil }
        guard items.count == indexPaths.count, ExportBatch(items) != nil else {
            indicateMissing()
            return false
        }
        return true
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard entries.indices.contains(indexPath.item) else { return nil }
        return entries[indexPath.item].resolve() as NSURL?
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        let ids = indexPaths.compactMap { entries.indices.contains($0.item) ? entries[$0.item].id : nil }
        session.animatesToStartingPositionsOnCancelOrFail = true
        beginExport(Set(ids))
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        finishExport(operation)
    }
}
