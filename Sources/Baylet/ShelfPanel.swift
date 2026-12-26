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

final class ShelfPanel: FloatingPanel, @MainActor QLPreviewPanelDataSource {
    let drop = DropSurface(frame: .zero)
    private let card = GlassFrame(radius: 24)
    var glass: NSGlassEffectView { card.material }
    private let container = FlippedView()
    private let panelMotion = Motion()
    private let exportMotion = Motion()
    private(set) var isClosing = false
    var isOpen: Bool { isVisible && !isClosing }
    private var presentedEdge: Edge = .right
    private var lastGrid: Bool?
    private var lastSize: NSSize = .zero
    private var lastAnchor: CGFloat?
    private let padding: CGFloat = 9
    private let gripSpace: CGFloat = 38
    let fileList = FileCollection()
    let previews = PreviewCache()
    let flow = NSCollectionViewFlowLayout()
    private let bodyView = FlippedView()
    private let scroll = NSScrollView()
    let handle = StackHandle(frame: NSRect(x: 10, y: 10, width: 130, height: 33))
    private let feedback = caption("", size: 12, weight: .medium)
    private var feedbackTimer: Timer?
    private let modes = NSSegmentedControl()
    private let more = NSButton()
    let search = NSSearchField()
    private let done = NSButton()
    private let noMatches = caption("没有匹配的文件", color: .secondaryLabelColor)
    private var source: [Entry] = []
    private var index = ShelfSearch()
    var isSearching: Bool { !search.isHidden }
    private let empty = FlippedView()
    private let prompt = caption("", size: 14, weight: .medium)
    private(set) var folderHints: [UUID: String] = [:]
    private var previewURLs: [URL] = []
    private weak var previewWindow: QLPreviewPanel?
    private(set) var entries: [Entry] = []
    var isGrid = false
    var bothEdges = false
    var gridChanged: ((Bool) -> Void)?
    var showSettings: (() -> Void)?
    private var outgoing: Set<UUID> = []
    private var initialOpacity: CGFloat = 1
    var isExporting: Bool { !outgoing.isEmpty }
    var didCopy: ((Set<UUID>) -> Void)?
    var undoRemoval: (() -> Void)?
    var repair: ((Entry) -> Void)?
    var keepCopy: ((Entry) -> Void)?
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
        drop.wantsLayer = true
        container.wantsLayer = true
        drop.addSubview(container)
        container.addSubview(card)
        container.layer?.shadowColor = NSColor.black.cgColor
        container.layer?.shadowOpacity = 0.13
        container.layer?.shadowOffset = CGSize(width: 0, height: -1)
        container.layer?.shadowRadius = 4
        glass.contentView = bodyView
        handle.owner = self
        bodyView.addSubview(handle)
        feedback.frame = NSRect(x: 16, y: 16, width: 159, height: 20)
        feedback.isHidden = true
        feedback.textColor = .secondaryLabelColor
        bodyView.addSubview(feedback)
        modes.segmentCount = 2
        modes.trackingMode = .selectOne
        modes.segmentStyle = .capsule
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
        modes.frame = NSRect(x: 183, y: 13, width: 81, height: 29)
        bodyView.addSubview(modes)
        more.image = symbol("ellipsis.circle", "更多")
        more.imagePosition = .imageOnly
        more.target = self
        more.action = #selector(menuFromButton(_:))
        more.frame = NSRect(x: 269, y: 13, width: 32, height: 29)
        more.bezelStyle = .accessoryBarAction
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.toolTip = "更多"
        bodyView.addSubview(more)
        search.frame = NSRect(x: 15, y: 12, width: 239, height: 28)
        search.placeholderString = "文件名或所在文件夹"
        search.setAccessibilityLabel("查找暂存项目")
        search.maximumRecents = 0
        search.recentsAutosaveName = nil
        search.delegate = self
        search.isHidden = true
        done.title = "完成"
        done.bezelStyle = .accessoryBarAction
        done.isBordered = false
        done.target = self
        done.action = #selector(finishSearch)
        done.frame = NSRect(x: 259, y: 12, width: 45, height: 28)
        done.isHidden = true
        bodyView.addSubview(search)
        bodyView.addSubview(done)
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
        scroll.wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = fileList
        bodyView.addSubview(scroll)
        noMatches.isHidden = true
        noMatches.alignment = .center
        bodyView.addSubview(noMatches)
        let sub = caption("只记录位置，原件留在原处", size: 12, color: .secondaryLabelColor)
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
        guard !isExporting else { return }
        let opening = !isOpen || edge != presentedEdge
        if opening {
            if !isVisible || edge != presentedEdge { panelMotion.stop(at: 0) }
            isClosing = false
            ignoresMouseEvents = false
        }
        layoutContent(records, on: screen, at: y, edge: edge)
        if opening {
            animateVisibility(true)
            for case let cell as ShelfCell in fileList.visibleItems() { cell.refresh(using: previews) }
        }
        if !isKeyWindow || opening { makeKeyAndOrderFront(nil) }
        if !isSearching, !entries.isEmpty { makeFirstResponder(fileList) }
    }

    private func animateVisibility(_ show: Bool, animated: Bool = true) {
        let duration = show ? 0.205 : 0.15
        panelMotion.play(to: show ? 1 : 0, duration: animated ? duration : 0, in: self) { [weak self] p in
            guard let self else { return }
            Motion.reveal(self.container, progress: p, fromRight: self.presentedEdge == .right,
                          distance: 37, scale: 0.77, verticalScale: 0.88)
        } completion: { [weak self] in
            guard let self, !show, self.isClosing else { return }
            self.orderOut(nil)
            self.isClosing = false
            self.ignoresMouseEvents = false
            // Keep the view available for subsequent offscreen layout checks.
            Motion.reveal(self.container, progress: 1, fromRight: false, distance: 0, scale: 1)
        }
    }

    func layoutContent(_ records: [Entry], on screen: NSScreen, at y: CGFloat, edge: Edge) {
        let selected = selectedIDs
        let changed = source != records
        let viewChanged = lastGrid != nil && lastGrid != isGrid
        let firstLayout = lastGrid == nil
        let retile = viewChanged && !changed && !entries.isEmpty
        let firstVisible = retile && selected.isEmpty ? fileList.indexPathsForVisibleItems().min() : nil
        let keepToolbar = isOpen && edge == presentedEdge && lastAnchor == y && screen.frame.intersects(frame)
        lastGrid = isGrid
        lastAnchor = y
        presentedEdge = edge
        if changed {
            let remaining = Set(records.map(\.id))
            previews.remove(Set(source.lazy.map(\.id).filter { !remaining.contains($0) }))
            source = records
            folderHints = FolderHints.forEntries(records)
            index = ShelfSearch(records)
        }
        if records.isEmpty, isSearching { setSearching(false) }
        prompt.stringValue = bothEdges ? "将文件拖到屏幕左边缘或右边缘" :
            (edge == .right ? "将文件拖到屏幕右边缘" : "将文件拖到屏幕左边缘")
        handle.update(count: records.count)
        modes.selectedSegment = isGrid ? 1 : 0
        let rows = isGrid ? (records.count + 2) / 3 : records.count
        let cellHeight: CGFloat = isGrid ? 87 : 38
        let height: CGFloat = records.isEmpty ? 186 : 68 + min(CGFloat(rows), isGrid ? 4 : 9) * cellHeight
        let usable = screen.visibleFrame
        // Reserve a reachable close target at the exact location of the grip.
        let shift = min(gripSpace - padding, max(0, usable.width - 316 - 2 * padding))
        var inner = edge.panel(size: CGSize(width: 316, height: height), in: usable, at: y)
            .offsetBy(dx: edge == .right ? -shift : shift, dy: 0)
        if keepToolbar {
            // Keep the view switcher beneath the pointer. Only move it if a
            // larger shelf needs screen space or a much shorter one would
            // leave the grip outside the card's vertical span.
            let bottom = usable.minY + padding
            let limit = min(usable.maxY - padding, y + inner.height - 16)
            let top = max(bottom + inner.height, min(frame.maxY - padding, limit))
            inner.origin.y = (top - inner.height).rounded()
        }
        let rect = inner.insetBy(dx: -padding, dy: -padding)
        if frame != rect { setFrame(rect, display: false) }
        let resized = lastSize != inner.size
        lastSize = inner.size
        if resized || firstLayout {
            container.frame = drop.bounds
            card.frame = drop.bounds.insetBy(dx: padding, dy: padding)
            container.layer?.shadowPath = CGPath(roundedRect: card.frame, cornerWidth: 25, cornerHeight: 25,
                                                  transform: nil)
            card.layoutSubtreeIfNeeded()
            empty.frame = NSRect(x: 1, y: 52, width: 316, height: 128)
            scroll.frame = NSRect(x: 11, y: 58, width: inner.width - 20, height: inner.height - 68)
            scroll.tile()
            noMatches.frame = NSRect(x: 13, y: floor(scroll.frame.midY) - 10, width: inner.width - 24, height: 20)
        }
        empty.isHidden = !records.isEmpty
        let width = scroll.contentSize.width
        let itemSize = NSSize(width: isGrid ? floor(width/3) : width, height: cellHeight)
        if flow.itemSize != itemSize { flow.itemSize = itemSize }
        if retile {
            // Switching layout preserves the data source and the current
            // selection. Retile the existing cells instead of reloading them.
            fileList.frame = NSRect(origin: .zero, size: scroll.contentSize)
            flow.invalidateLayout()
            fileList.layoutSubtreeIfNeeded()
            for case let cell as ShelfCell in fileList.visibleItems() {
                cell.retile(grid: isGrid, size: itemSize)
            }
            if let first = fileList.selectionIndexPaths.min() {
                fileList.scrollToItems(at: [first], scrollPosition: .nearestVerticalEdge)
            } else if let firstVisible {
                fileList.scrollToItems(at: [firstVisible], scrollPosition: .top)
            }
        } else if changed || resized || viewChanged || firstLayout {
            updateResults(keeping: selected)
        } else if !isOpen && selected.isEmpty { fileList.scroll(.zero) }
        if viewChanged && isOpen && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.14
            scroll.layer?.add(fade, forKey: "view")
        }
    }

    func updateResults(keeping selected: Set<UUID>) {
        entries = isSearching ? index.matches(search.stringValue) : source
        noMatches.isHidden = !isSearching || !entries.isEmpty
        scroll.isHidden = entries.isEmpty
        fileList.frame = NSRect(origin: .zero, size: scroll.contentSize)
        fileList.reloadData()
        flow.invalidateLayout()
        focus(selected)
        if fileList.selectionIndexPaths.isEmpty && (isSearching || !isVisible) { fileList.scroll(.zero) }
    }

    private func setSearching(_ enabled: Bool) {
        if !enabled {
            if search.currentEditor() != nil { makeFirstResponder(fileList) }
            search.stringValue = ""
        }
        search.isHidden = !enabled
        done.isHidden = !enabled
        modes.isHidden = enabled
        more.isHidden = enabled
        handle.isHidden = enabled
    }

    func showSearch() {
        guard !isExporting, !source.isEmpty else { return }
        hideFeedback()
        setSearching(true)
        makeFirstResponder(search)
        search.selectText(nil)
    }

    @objc func finishSearch() {
        guard isSearching, !isExporting else { return }
        let selected = selectedIDs
        setSearching(false)
        updateResults(keeping: selected)
        if selected.isEmpty { fileList.scroll(.zero) }
        makeFirstResponder(fileList)
    }

    var selectedEntries: [Entry] {
        fileList.selectionIndexPaths.sorted().compactMap { entries.indices.contains($0.item) ? entries[$0.item] : nil }
    }
    var selectedIDs: Set<UUID> { Set(selectedEntries.map(\.id)) }
    var selectedURLs: [URL] { selectedEntries.compactMap { $0.resolve() } }

    @objc private func menuFromButton(_ sender: NSButton) { showOptions?(sender) }
    @objc private func pickFiles() { choose?() }

    @objc private func switchMode() { setGrid(modes.selectedSegment == 1) }

    private func setGrid(_ value: Bool) {
        guard isGrid != value, !isExporting else { return }
        isGrid = value
        gridChanged?(isGrid)
        relayout?()
    }

    func itemMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let selection = selectedEntries
        let urls = selectedURLs
        let canOpen = !selection.isEmpty && urls.count == selection.count
        menu.action("打开", self, #selector(openSelected), symbol: "arrow.up.forward.app", enabled: canOpen)
        menu.action("快速查看", self, #selector(preview), symbol: "eye", enabled: canOpen)
        menu.action("在访达中显示", self, #selector(reveal), symbol: "folder", enabled: canOpen)
        if canOpen, urls.count == 1, IndependentCopy.supports(urls[0]) {
            menu.action("保留独立副本…", self, #selector(copySelected), symbol: "doc.on.doc")
        }
        if !canOpen && selection.count == 1 {
            menu.action("重新定位原件…", self, #selector(repairSelected), symbol: "link")
        }
        menu.addItem(.separator())
        menu.action("从暂存区移除", self, #selector(removeSelected), symbol: "minus.circle")
        return menu
    }

    @objc func copySelected() {
        let selection = selectedEntries
        guard !isExporting, selection.count == 1 else { return }
        keepCopy?(selection[0])
    }

    @objc func repairSelected() {
        if let entry = selectedEntries.first { repair?(entry) }
    }

    func focus(_ ids: Set<UUID>) {
        let indices = entries.indices.filter { ids.contains(entries[$0].id) }
        fileList.selectionIndexPaths = Set(indices.map { IndexPath(item: $0, section: 0) })
        if let first = indices.first {
            fileList.scrollToItems(at: [IndexPath(item: first, section: 0)], scrollPosition: .nearestVerticalEdge)
        }
    }

    func selectAllFiles() {
        guard !entries.isEmpty else { return }
        makeFirstResponder(fileList)
        fileList.selectionIndexPaths = Set(entries.indices.map { IndexPath(item: $0, section: 0) })
    }

    func beginExport(_ ids: Set<UUID>) {
        guard !ids.isEmpty, !isExporting else { return }
        if exportMotion.running {
            exportMotion.stop()
            alphaValue = initialOpacity
        }
        initialOpacity = alphaValue
        outgoing = ids
        ignoresMouseEvents = true
        exportMotion.stop(at: 1)
        exportMotion.play(to: 0.18, duration: 0.14, in: self) { [weak self] amount in
            guard let self else { return }
            self.alphaValue = self.initialOpacity * amount
        }
    }

    func finishExport(_ operation: NSDragOperation) {
        guard isExporting else { return }
        let sent = outgoing
        outgoing = []
        ignoresMouseEvents = false
        if operation.isEmpty {
            exportMotion.play(to: 1, duration: 0.14, in: self) { [weak self] amount in
                guard let self else { return }
                self.alphaValue = self.initialOpacity * amount
            }
        } else {
            exportMotion.stop()
            dismiss(animated: false)
            alphaValue = initialOpacity
            if operation == .copy { didCopy?(sent) }
        }
    }

    func indicateMissing() {
        notify("原件不可用，右键重新定位")
    }

    func notify(_ message: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        guard !isSearching else { return }
        feedbackTimer?.invalidate()
        feedback.stringValue = message
        handle.isHidden = true
        feedback.isHidden = false
        feedbackTimer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideFeedback() }
        }
    }

    private func hideFeedback() {
        feedbackTimer?.invalidate()
        feedback.isHidden = true
        handle.isHidden = isSearching
    }

    @objc func removeSelected() {
        guard !isExporting, !selectedIDs.isEmpty else { return }
        remove?(selectedIDs)
    }
    @objc func reveal() {
        guard !selectedEntries.isEmpty else { return }
        guard let urls = ExportBatch(selectedEntries)?.files else { indicateMissing(); return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
    @objc func openSelected() {
        guard !selectedEntries.isEmpty else { return }
        guard let urls = ExportBatch(selectedEntries)?.files else { indicateMissing(); return }
        for url in urls { NSWorkspace.shared.open(url) }
    }

    @objc func preview() {
        guard !selectedEntries.isEmpty else { return }
        guard let urls = ExportBatch(selectedEntries)?.files else { indicateMissing(); return }
        previewURLs = urls
        guard !previewURLs.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.orderOut(nil); return }
        panel.makeKeyAndOrderFront(nil)
        panel.updateController()
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }
    // These Objective-C responder callbacks run synchronously on the AppKit
    // thread but are imported on NSObject without its actor isolation.
    override nonisolated func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { !previewURLs.isEmpty }
    }
    override nonisolated func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            previewWindow = panel
            panel.dataSource = self
        }
    }
    override nonisolated func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            previewWindow = nil
        }
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard previewURLs.indices.contains(index) else { return nil }
        return previewURLs[index] as NSURL
    }

    override func cancelOperation(_ sender: Any?) {
        if isSearching { finishSearch() } else { dismiss() }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !isExporting else { return false }
        let editing = isSearching && search.currentEditor() != nil
        if event.keyCode == 53 {
            if editing, (firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            cancelOperation(nil)
            return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case ",": showSettings?(); return true
            case "f": showSearch(); return true
            case "a":
                if editing { search.selectText(nil) } else { selectAllFiles() }
                return true
            case "1": setGrid(true); return true
            case "2": setGrid(false); return true
            case "z" where !editing: undoRemoval?(); return true
            case "r" where !editing: reveal(); return true
            case "w": dismiss(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    // A click opens a persistent target. Moving across the gap to the grip or
    // another display must not dismiss the shelf under the user's pointer.
    func dismiss(animated: Bool = true) {
        guard !isExporting else { return }
        if isClosing && animated { return }
        if exportMotion.running {
            exportMotion.stop()
            alphaValue = initialOpacity
        }
        if isSearching {
            setSearching(false)
            // Discard the filtered layout even if the backing records did not
            // change. The next open must show the entire shelf.
            lastGrid = nil
        }
        hideFeedback()
        drop.resetDrag()
        fileList.selectionIndexPaths = []
        previewWindow?.orderOut(nil)
        previewURLs.removeAll()
        guard isVisible else { return }
        let wasOpen = isOpen
        isClosing = true
        ignoresMouseEvents = true
        animateVisibility(false, animated: animated)
        if wasOpen { didClose?() }
    }
}
