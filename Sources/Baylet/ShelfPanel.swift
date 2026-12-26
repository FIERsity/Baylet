import AppKit
import Quartz
import ShelfCore

@MainActor extension NSMenu {
    @discardableResult
    func action(_ title: String, _ target: AnyObject, _ selector: Selector, symbol icon: String? = nil,
                enabled: Bool = true, checked: Bool = false) -> NSMenuItem {
        let item = addItem(withTitle: title, action: selector, keyEquivalent: "")
        item.target = target
        item.isEnabled = enabled
        item.state = checked ? .on : .off
        if let icon { item.image = symbol(icon, title) }
        return item
    }
}

final class ShelfPanel: FloatingPanel, QLPreviewPanelDataSource {
    let drop = DropSurface(frame: .zero)
    let glass = NSGlassEffectView()
    let fileList = FileCollection()
    let flow = NSCollectionViewFlowLayout()
    private let bodyView = FlippedView()
    private let scroll = NSScrollView()
    private let count = caption("", size: 14, weight: .medium, color: .secondaryLabelColor)
    private let modes = NSSegmentedControl()
    private let empty = FlippedView()
    private var previewURLs: [URL] = []
    private var closeTimer: Timer?
    private weak var previewWindow: QLPreviewPanel?
    private(set) var entries: [Entry] = []
    var isGrid = UserDefaults.standard.bool(forKey: "grid")
    var isExporting = false
    var didClose: (() -> Void)?
    var remove: ((Set<UUID>) -> Void)?
    var showOptions: ((NSView) -> Void)?
    var choose: (() -> Void)?
    var relayout: (() -> Void)?
    var showingPreview: Bool { previewWindow?.isVisible == true }

    init() {
        super.init(keys: true)
        title = "Baylet · 暂存区"
        contentView = drop
        drop.addSubview(glass)
        drop.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                            owner: self, userInfo: nil))
        glass.style = .regular
        glass.cornerRadius = 24
        glass.contentView = bodyView
        let title = caption("暂存区", size: 16, weight: .semibold)
        title.frame = NSRect(x: 18, y: 16, width: 54, height: 23)
        count.frame = NSRect(x: 73, y: 17, width: 55, height: 22)
        bodyView.addSubview(title)
        bodyView.addSubview(count)
        modes.segmentCount = 2
        modes.trackingMode = .selectOne
        modes.segmentStyle = .automatic
        modes.controlSize = .regular
        modes.setImage(symbol("list.bullet", "列表"), forSegment: 0)
        modes.setImage(symbol("square.grid.2x2", "网格"), forSegment: 1)
        modes.setWidth(33, forSegment: 0)
        modes.setWidth(33, forSegment: 1)
        modes.setToolTip("列表", forSegment: 0)
        modes.setToolTip("网格", forSegment: 1)
        modes.selectedSegment = isGrid ? 1 : 0
        modes.target = self
        modes.action = #selector(switchMode)
        modes.frame = NSRect(x: 181, y: 12, width: 81, height: 29)
        bodyView.addSubview(modes)
        let more = NSButton(image: symbol("ellipsis.circle", "更多"), target: self, action: #selector(menuFromButton(_:)))
        more.frame = NSRect(x: 269, y: 12, width: 32, height: 29)
        more.bezelStyle = .accessoryBarAction
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.toolTip = "更多"
        bodyView.addSubview(more)
        let rule = NSBox(frame: NSRect(x: 18, y: 51, width: 280, height: 1))
        rule.boxType = .separator
        bodyView.addSubview(rule)
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 0
        flow.sectionInset = NSEdgeInsets()
        fileList.collectionViewLayout = flow
        fileList.backgroundColors = [.clear]
        fileList.isSelectable = true
        fileList.allowsMultipleSelection = true
        fileList.setDraggingSourceOperationMask(.copy, forLocal: false)
        fileList.setDraggingSourceOperationMask([], forLocal: true)
        fileList.register(ShelfCell.self, forItemWithIdentifier: ShelfCell.reuse)
        fileList.shelfPanel = self
        fileList.dataSource = self
        fileList.delegate = self
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = fileList
        bodyView.addSubview(scroll)
        let prompt = caption("将文件拖到屏幕边缘", size: 14, weight: .medium)
        let sub = caption("暂存区会保留原件的位置", size: 12, color: .secondaryLabelColor)
        for (i,label) in [prompt, sub].enumerated() {
            label.frame = NSRect(x: 0, y: 18 + 23*i, width: 316, height: 21)
            label.alignment = .center
            empty.addSubview(label)
        }
        let add = NSButton(title: "选取文件…", target: self, action: #selector(pickFiles))
        add.bezelStyle = .rounded
        add.frame = NSRect(x: 103, y: 76, width: 110, height: 32)
        empty.addSubview(add)
        bodyView.addSubview(empty)
        drop.enter = { [weak self] _ in self?.glass.tintColor = .controlAccentColor.withAlphaComponent(0.24) }
        drop.leave = { [weak self] in self?.glass.tintColor = nil }
    }

    func present(_ records: [Entry], on screen: NSScreen, at y: CGFloat, edge: Edge) {
        let selected = selectedIDs
        entries = records
        count.stringValue = "\(records.count)"
        modes.selectedSegment = isGrid ? 1 : 0
        let rows = isGrid ? (records.count + 2) / 3 : records.count
        let cellHeight: CGFloat = isGrid ? 87 : 38
        let height: CGFloat = records.isEmpty ? 186 : 68 + min(CGFloat(rows), isGrid ? 4 : 9) * cellHeight
        let rect = edge.panel(size: CGSize(width: 316, height: height), in: screen.visibleFrame, at: y)
        setFrame(rect, display: true)
        glass.frame = drop.bounds
        empty.frame = NSRect(x: 0, y: 52, width: 316, height: 128)
        empty.isHidden = !records.isEmpty
        scroll.isHidden = records.isEmpty
        scroll.frame = NSRect(x: 10, y: 57, width: rect.width - 20, height: rect.height - 68)
        scroll.tile()
        let width = scroll.contentSize.width
        flow.itemSize = NSSize(width: isGrid ? floor(width/3) : width, height: cellHeight)
        fileList.frame = NSRect(origin: .zero, size: scroll.contentSize)
        fileList.reloadData()
        flow.invalidateLayout()
        fileList.selectionIndexPaths = Set(entries.indices.filter { selected.contains(entries[$0].id) }
            .map { IndexPath(item: $0, section: 0) })
        if !isVisible { fileList.scroll(.zero) }
        makeKeyAndOrderFront(nil)
        if !entries.isEmpty { makeFirstResponder(fileList) }
    }

    var selectedEntries: [Entry] {
        fileList.selectionIndexPaths.sorted().compactMap { entries.indices.contains($0.item) ? entries[$0.item] : nil }
    }
    var selectedIDs: Set<UUID> { Set(selectedEntries.map(\.id)) }
    var selectedURLs: [URL] { selectedEntries.compactMap { $0.resolve() } }

    @objc private func menuFromButton(_ sender: NSButton) { showOptions?(sender) }
    @objc private func pickFiles() { choose?() }

    @objc private func switchMode() {
        isGrid = modes.selectedSegment == 1
        UserDefaults.standard.set(isGrid, forKey: "grid")
        relayout?()
    }

    func itemMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let canOpen = !selectedURLs.isEmpty
        menu.action("打开", self, #selector(openSelected), symbol: "arrow.up.forward.app", enabled: canOpen)
        menu.action("快速查看", self, #selector(preview), symbol: "eye", enabled: canOpen)
        menu.action("在访达中显示", self, #selector(reveal), symbol: "folder", enabled: canOpen)
        menu.addItem(.separator())
        menu.action("从暂存区移除", self, #selector(removeSelected), symbol: "minus.circle")
        return menu
    }

    @objc func removeSelected() { remove?(selectedIDs) }
    @objc func reveal() { NSWorkspace.shared.activateFileViewerSelecting(selectedURLs) }
    @objc func openSelected() { for url in selectedURLs { NSWorkspace.shared.open(url) } }

    @objc func preview() {
        previewURLs = selectedURLs
        guard !previewURLs.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.orderOut(nil); return }
        panel.makeKeyAndOrderFront(nil)
        panel.updateController()
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { !previewURLs.isEmpty }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        previewWindow = panel
        panel.dataSource = self
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        previewWindow = nil
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { previewURLs[index] as NSURL }

    override func cancelOperation(_ sender: Any?) { dismiss() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "a": fileList.selectAll(nil); return true
            case "r": reveal(); return true
            case "w": dismiss(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    override func mouseEntered(with event: NSEvent) {
        closeTimer?.invalidate()
    }

    override func mouseExited(with event: NSEvent) {
        closeTimer?.invalidate()
        // Only leave after the pointer has actually visited the panel. Opening it
        // from the menu bar or a shortcut must give the user time to reach it.
        closeTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, !self.isExporting, !self.showingPreview,
                      NSApp.modalWindow == nil, NSEvent.pressedMouseButtons == 0,
                      !self.frame.contains(NSEvent.mouseLocation) else { return }
                self.dismiss()
            }
        }
    }

    func dismiss() {
        closeTimer?.invalidate()
        previewWindow?.orderOut(nil)
        orderOut(nil)
        didClose?()
    }
}
