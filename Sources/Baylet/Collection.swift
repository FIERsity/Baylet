import AppKit
import ShelfCore

final class ShelfCell: NSCollectionViewItem {
    static let reuse = NSUserInterfaceItemIdentifier("file")
    private var labels: [NSTextField] = []
    private var available = true

    override func loadView() {
        view = FlippedView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 9
        view.layer?.cornerCurve = .continuous
    }

    func configure(_ entry: Entry, folder: String?, grid: Bool, size: NSSize) {
        view.subviews.forEach { $0.removeFromSuperview() }
        let url = entry.resolve()
        available = url != nil
        let name = (url ?? entry.lastURL).lastPathComponent
        let detailText = Self.detail(url)
        let subline = grid && !available ? "原件不可用" : folder
        let iconSide: CGFloat = grid ? (subline == nil ? 54 : 43) : 26
        let image = FileIcon(url: url, side: iconSide)
        let title = caption(name, size: grid ? 11.5 : 13, weight: .medium)
        labels = [title]
        if grid {
            image.frame.origin = NSPoint(x: (size.width - iconSide)/2, y: 5)
            title.frame = NSRect(x: 3, y: subline == nil ? 63 : 49, width: size.width - 6, height: 16)
            title.alignment = .center
        } else {
            image.frame.origin = NSPoint(x: 8, y: 6)
            title.frame = NSRect(x: 43, y: subline == nil ? 10 : 2, width: size.width - 124, height: 19)
            let detail = caption(detailText, size: 11.5, color: .secondaryLabelColor)
            detail.frame = NSRect(x: size.width - 79, y: 11, width: 70, height: 17)
            detail.alignment = .right
            labels.append(detail)
            view.addSubview(detail)
        }
        if let subline {
            let hint = caption(subline, size: grid ? 10.5 : 11, color: .secondaryLabelColor)
            hint.frame = grid ? NSRect(x: 3, y: 65, width: size.width - 6, height: 15)
                              : NSRect(x: 43, y: 20, width: size.width - 124, height: 15)
            hint.alignment = grid ? .center : .natural
            labels.append(hint)
            view.addSubview(hint)
        }
        view.addSubview(image)
        view.addSubview(title)
        view.toolTip = (url ?? entry.lastURL).path + (available ? "" : "（原件不可用）")
        view.setAccessibilityLabel([name, folder, detailText].compactMap { $0 }.joined(separator: "，"))
        drawSelection()
    }

    static func detail(_ url: URL?) -> String {
        guard let url else { return "原件不可用" }
        let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isPackageKey])
        if info?.isPackage == true { return "包" }
        if info?.isDirectory == true { return "文件夹" }
        guard let n = info?.fileSize else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }

    override var isSelected: Bool { didSet { drawSelection() } }

    private func drawSelection() {
        guard isViewLoaded else { return }
        view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.cgColor : nil
        for (i, label) in labels.enumerated() {
            label.textColor = isSelected ? .white : (i == 0 && available ? .labelColor : .secondaryLabelColor)
        }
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
        cell.configure(entry, folder: folderHints[entry.id], grid: isGrid, size: flow.itemSize)
        return cell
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
