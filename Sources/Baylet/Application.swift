import AppKit
import ServiceManagement
import ShelfCore

@MainActor
final class Application: NSObject, NSApplicationDelegate {
    private let defaults: UserDefaults
    private let shortcut = Shortcut()
    private var shelf: Shelf!
    let popover = ShelfPanel()
    private var status: NSStatusItem?
    private var trayHasFiles: Bool?
    private(set) var edges: [EdgeShelf] = []
    private weak var current: EdgeShelf?
    private var pointerMonitor: Any?
    private var releaseWatch: CADisplayLink?
    private var pendingEnd: DispatchWorkItem?
    private var gesture: DragIntent?
    private var dragBoard: NSPasteboard { NSPasteboard(name: .drag) }
    private let preferences: ShelfPreferences
    private var settings: SettingsWindow?
    private var usingDialogs = false
    private var copyActivity: CopyActivity?
    private var quittingAfterCopy = false
    private var refreshTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferences = ShelfPreferences(defaults: defaults)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let opened: Shelf
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
            // Each signed build uses its own support folder. Test bundles have
            // a separate bundle name and never open the user's production shelf.
            let bundleName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Baylet"
            let folder = bundleName.hasPrefix("Baylet-QA-") ? (bundleName as NSString).lastPathComponent : "Baylet"
            opened = try Shelf(directory: dir.appendingPathComponent(folder, isDirectory: true))
        } catch {
            warn("无法打开暂存记录", "现有记录已保留。\n\(error.localizedDescription)")
            NSApp.terminate(nil)
            return
        }
        attach(opened, statusItem: NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength))
        shortcut.press = { [weak self] in self?.toggle() }
        if preferences.shortcut { configureShortcut(true) }
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching:
            [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown]) {
                [weak self] event in self?.observePointer(event)
            }
        if !defaults.bool(forKey: "welcomed") {
            show(on: nil)
            defaults.set(true, forKey: "welcomed")
        }
    }

    /// Bind a shelf independently of the global event monitor and login items.
    func attach(_ shelf: Shelf, statusItem: NSStatusItem? = nil) {
        self.shelf = shelf
        status = statusItem
        trayHasFiles = nil
        if let button = status?.button {
            button.target = self
            button.action = #selector(statusClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        popover.isGrid = preferences.grid
        popover.gridChanged = { [weak self] grid in
            self?.preferences.grid = grid
            self?.refreshSettings()
        }
        popover.showSettings = { [weak self] in self?.openSettings() }
        popover.didClose = { [weak self] in self?.syncEdges() }
        popover.showOptions = { [weak self] button in self?.options(button) }
        popover.choose = { [weak self] in self?.choose() }
        popover.relayout = { [weak self] in self?.render() }
        popover.remove = { [weak self] ids in self?.remove(ids) }
        popover.didCopy = { [weak self] ids in
            if self?.preferences.removeAfterCopy == true { self?.remove(ids) }
        }
        popover.undoRemoval = { [weak self] in self?.undoLastRemoval() }
        popover.repair = { [weak self] in self?.locate($0) }
        popover.keepCopy = { [weak self] in self?.chooseCopyFolder($0) }
        popover.drop.receive = { [weak self] urls in self?.add(urls) ?? false }
        rebuild()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let copyActivity else { return .terminateNow }
        quittingAfterCopy = true
        copyActivity.cancel()
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTask?.cancel()
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        stopWatching()
        edges.forEach { $0.retire() }
        _ = shortcut.setEnabled(false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if shelf != nil { show(on: nil) }
        return true
    }

    @objc private func rebuild() {
        popover.dismiss(animated: false)
        stopWatching()
        current = nil
        edges.forEach { $0.retire() }
        edges = []
        let screens = NSScreen.screens
        let mode = preferences.edge
        popover.bothEdges = mode == .both
        for screen in screens {
            let neighbors = screens.filter { $0 !== screen }.map(\.frame)
            for edge in mode.enabledEdges {
                let bands = edge.activationBands(screen: screen.frame, visible: screen.visibleFrame, others: neighbors)
                guard let band = bands.first else { continue }
                let side = EdgeShelf(screen: screen, edge: edge, band: band,
                                     additional: Array(bands.dropFirst()), height: preferences.height)
                side.clicked = { [weak self, weak side] in
                    guard let self, let side else { return }
                    if self.popover.isOpen && self.current === side { self.popover.dismiss() }
                    else { self.show(on: side) }
                }
                side.options = { [weak self] in self?.options($0) }
                side.received = { [weak self] in self?.add($0) ?? false }
                edges.append(side)
            }
        }
        syncEdges()
    }

    private func syncEdges() {
        edges.forEach { $0.update(shelf.entries, hidden: false, expanded: popover.isOpen && $0 === current) }
        guard let button = status?.button else { return }
        let action = popover.isOpen ? "收起" : "打开"
        let count = shelf.entries.count
        button.toolTip = "Baylet · \(count) 项\n点按\(action) · 右键查看选项"
        button.setAccessibilityLabel("Baylet，\(action)暂存区，\(count) 项")
        let hasFiles = count > 0
        if trayHasFiles != hasFiles {
            trayHasFiles = hasFiles
            let icon = symbol(hasFiles ? "tray.full" : "tray", "Baylet")
            icon.isTemplate = true
            button.image = icon
        }
    }

    private func observePointer(_ event: NSEvent) {
        guard !popover.isExporting, !usingDialogs else { return }
        if event.type == .leftMouseUp { scheduleEnd(); return }
        let dragged = event.type == .leftMouseDragged
        if !dragged {
            let point = NSEvent.mouseLocation
            // A status item may live in another process's menu bar window.
            // Its own action, not the outside-click monitor, owns that press.
            if let button = status?.button, let window = button.window,
               window.convertToScreen(button.convert(button.bounds, to: nil)).contains(point) { return }
            if edges.contains(where: { $0.panel.isVisible && $0.panel.frame.contains(point) }) { return }
            if popover.isOpen && !popover.showingPreview { popover.dismiss() }
        }
        guard dragged || event.type == .leftMouseDown else { return }
        if !dragged || releaseWatch == nil {
            stopWatching()
            let location = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) ?? NSScreen.main
                else { return }
            gesture = DragIntent(start: location, change: dragBoard.changeCount, alreadyDragging: dragged)
            // Finder can consume mouse events. While the button is held, fill
            // those gaps at display cadence, never on an idle polling timer.
            let watch = screen.displayLink(target: self, selector: #selector(trackPress(_:)))
            releaseWatch = watch
            watch.add(to: .main, forMode: .common)
        }
        if dragged { followDrag() }
    }

    @objc private func trackPress(_ link: CADisplayLink) {
        if link === releaseWatch { followDrag() }
    }

    private func followDrag() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else { scheduleEnd(); return }
        guard var intent = gesture else { return }
        let location = NSEvent.mouseLocation
        for side in edges {
            if side.receiving {
                side.follow(location)
                continue
            }
            guard side.screen.frame.contains(location),
                  let band = intent.approach(at: location, bands: side.bands) else {
                side.disarm()
                continue
            }
            let board = dragBoard
            let evidence: DragIntent.Evidence
            if board.changeCount == intent.initialChange || board.types?.isEmpty != false {
                evidence = .unknown
            } else {
                evidence = board.availableType(from: [.fileURL]) == nil ? .unsupported : .files
            }
            if let area = intent.receiver(near: band, edge: side.edge, evidence: evidence) {
                side.arm(in: area)
            } else {
                side.disarm()
            }
        }
        gesture = intent
    }

    private func scheduleEnd() {
        guard let watch = releaseWatch else { return }
        watch.invalidate()
        releaseWatch = nil
        gesture = nil
        if !edges.contains(where: { $0.receiving }) {
            stopWatching()
            return
        }
        // Preserve the destination until AppKit has delivered the drop.
        let finish = DispatchWorkItem { [weak self] in self?.stopWatching() }
        pendingEnd = finish
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: finish)
    }

    private func stopWatching() {
        pendingEnd?.cancel()
        pendingEnd = nil
        gesture = nil
        releaseWatch?.invalidate()
        releaseWatch = nil
        edges.forEach { $0.disarm() }
    }

    @objc private func statusClick(_ button: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseDown || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            options(button)
        } else { toggle() }
    }

    @objc func toggle() {
        if popover.isOpen { popover.dismiss() }
        else { show(on: nil) }
    }

    private func show(on side: EdgeShelf?) {
        guard !usingDialogs, !popover.isExporting else { return }
        stopWatching()
        current = side ?? EdgeShelf.nearest(in: edges, to: NSEvent.mouseLocation)
        render()
        refreshInBackground()
    }

    private func refreshInBackground() {
        refreshTask?.cancel()
        let snapshot = shelf.entries
        guard !snapshot.isEmpty else { return }
        refreshTask = Task { [weak self] in
            let refreshed = await Task.detached(priority: .utility) {
                Shelf.refreshedEntries(snapshot)
            }.value
            guard !Task.isCancelled, let self, !self.popover.isExporting else { return }
            do {
                if try self.shelf.applyRefresh(refreshed, replacing: snapshot) {
                    if self.popover.isOpen && !self.popover.showingPreview && !self.usingDialogs {
                        self.render()
                    } else {
                        self.syncEdges()
                    }
                }
            } catch { self.fail(error) }
        }
    }

    private func render(activate: Bool = true) {
        guard let screen = current?.screen ?? NSScreen.main else { return }
        let anchor = current?.anchor ?? preferences.height.anchor(in: screen.visibleFrame)
        let edge = current?.edge ?? (preferences.edge == .left ? .left : .right)
        if activate { popover.present(shelf.entries, on: screen, at: anchor, edge: edge) }
        else { popover.layoutContent(shelf.entries, on: screen, at: anchor, edge: edge) }
        syncEdges()
    }

    @discardableResult private func add(_ urls: [URL]) -> Bool {
        do {
            let inserted = try shelf.add(urls)
            syncEdges()
            refreshInBackground()
            if popover.isOpen {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.popover.isOpen else { return }
                    self.popover.finishSearch()
                    self.render()
                    self.popover.focus(Set(inserted))
                }
            }
            return true
        } catch { fail(error); return false }
    }

    private func remove(_ ids: Set<UUID>) {
        do {
            guard !ids.isEmpty else { return }
            try shelf.remove(ids)
            if popover.isOpen {
                render()
                popover.notify("已移除 " + String(ids.count) + " 项，⌘Z 撤销")
            } else {
                syncEdges()
            }
        } catch { fail(error) }
    }

    private func options(_ button: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.action(popover.isOpen ? "收起暂存区" : "打开暂存区", self, #selector(toggle), symbol: "tray")
        menu.action("添加文件或文件夹…", self, #selector(choose), symbol: "plus")
        menu.action("查找暂存项目…", self, #selector(find), symbol: "magnifyingglass",
                    enabled: !shelf.entries.isEmpty).keyEquivalent = "f"
        if shelf.canUndoRemoval {
            menu.action("撤销上次移除", self, #selector(undoLastRemoval), symbol: "arrow.uturn.backward")
        }
        menu.action("清空暂存区…", self, #selector(clearShelf), symbol: "minus.circle", enabled: !shelf.entries.isEmpty)
        menu.addItem(.separator())
        let location = menu.addItem(withTitle: "停靠位置", action: nil, keyEquivalent: "")
        location.image = symbol("rectangle.split.3x1", "停靠位置")
        let choices = NSMenu()
        for mode in EdgeMode.allCases {
            let item = choices.action(mode.title, self, #selector(changeEdge(_:)), checked: preferences.edge == mode)
            item.representedObject = mode.rawValue
        }
        location.submenu = choices
        menu.action("设置…", self, #selector(openSettings), symbol: "gearshape").keyEquivalent = ","
        menu.addItem(.separator())
        menu.action("退出 Baylet", self, #selector(quit), symbol: "power")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY : 0), in: button)
    }

    @objc private func find() {
        guard !usingDialogs, !popover.isExporting else { return }
        if !popover.isOpen { show(on: nil) }
        popover.showSearch()
    }

    @objc private func undoLastRemoval() {
        guard shelf.canUndoRemoval, !popover.isExporting else { return }
        do {
            let ids = try shelf.undoRemoval()
            popover.finishSearch()
            show(on: current)
            popover.focus(ids)
            popover.notify("已恢复 " + String(ids.count) + " 项")
        } catch { fail(error) }
    }

    private func locate(_ entry: Entry) {
        guard !usingDialogs, !popover.isExporting else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "重新定位"
        panel.message = "请选择要关联到「" + entry.lastURL.lastPathComponent + "」的原件。"
        panel.level = .modalPanel
        usingDialogs = true
        let accepted = panel.runModal() == .OK
        usingDialogs = false
        guard accepted, let url = panel.url else { return }
        do {
            try shelf.relink(entry.id, to: url)
            popover.finishSearch()
            show(on: current)
            popover.focus([entry.id])
            popover.notify("已重新定位原件")
        } catch { fail(error) }
    }

    private func chooseCopyFolder(_ entry: Entry) {
        guard !usingDialogs, !popover.isExporting else { return }
        if let copyActivity { copyActivity.present(); return }
        guard let source = entry.resolve(), IndependentCopy.supports(source) else {
            popover.indicateMissing()
            return
        }
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.canCreateDirectories = true
        chooser.allowsMultipleSelection = false
        chooser.message = "选择文件夹保存「" + source.lastPathComponent + "」的副本。暂存区将改用副本，移除记录不会删除它。"
        chooser.prompt = "保留副本"
        chooser.level = .modalPanel
        usingDialogs = true
        let response = chooser.runModal()
        usingDialogs = false
        guard response == .OK, let directory = chooser.url else { return }
        let activity = CopyActivity(source: source, directory: directory)
        copyActivity = activity
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.copyActivity = nil
                if self.quittingAfterCopy { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            do {
                let copy = try await activity.run()
                self.connectCopy(copy, source: source, id: entry.id)
            } catch is CancellationError {
                if self.popover.isOpen { self.popover.notify("已取消复制") }
            } catch {
                if !self.quittingAfterCopy { self.fail(error) }
            }
        }
    }

    private func connectCopy(_ copy: URL, source: URL, id: UUID) {
        do {
            guard try shelf.adoptCopy(id, from: source, at: copy) else {
                if !quittingAfterCopy { warn("副本已保存", "原暂存记录已更改。副本留在以下位置。\n" + copy.path) }
                return
            }
            if popover.isOpen, !popover.isExporting, !popover.showingPreview, !usingDialogs, !quittingAfterCopy {
                popover.finishSearch()
                render()
                popover.focus([id])
                popover.notify("已保留独立副本")
            } else {
                syncEdges()
            }
        } catch {
            if !quittingAfterCopy {
                warn("副本已保存，暂存记录未更新", copy.path + "\n" + error.localizedDescription)
            }
        }
    }

    @objc private func clearShelf() {
        let alert = NSAlert()
        alert.messageText = "移除 \(shelf.entries.count) 条暂存记录？"
        alert.informativeText = "所有原文件和文件夹都会留在原处。"
        alert.addButton(withTitle: "清空记录")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        usingDialogs = true
        let confirm = alert.runModal() == .alertFirstButtonReturn
        usingDialogs = false
        if confirm { remove(Set(shelf.entries.map(\.id))) }
    }

    @objc private func choose() {
        usingDialogs = true
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "暂存"
        panel.level = .modalPanel
        let accepted = panel.runModal() == .OK
        usingDialogs = false
        if accepted, add(panel.urls), !popover.isOpen { show(on: nil) }
    }

    @objc private func changeEdge(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let mode = EdgeMode(rawValue: raw) else { return }
        apply(.edge(mode))
    }

    @objc private func openSettings() {
        guard !usingDialogs, !popover.isExporting else { return }
        stopWatching()
        popover.dismiss()
        if settings == nil {
            let window = SettingsWindow()
            window.onFocus = { [weak self] in self?.refreshSettings() }
            window.pane.onChange = { [weak self] in self?.apply($0) }
            settings = window
        }
        refreshSettings()
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    private func refreshSettings() {
        guard let settings else { return }
        let login: LoginState = switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
        settings.pane.refresh(preferences, login: login)
    }

    private func apply(_ change: SettingsChange) {
        defer { refreshSettings() }
        guard !popover.isExporting, !usingDialogs else { return }
        switch change {
        case .edge(let mode):
            guard mode != preferences.edge else { return }
            preferences.edge = mode
            rebuild()
        case .height(let height):
            guard height != preferences.height else { return }
            preferences.height = height
            rebuild()
        case .grid(let grid):
            preferences.grid = grid
            popover.isGrid = grid
            if popover.isOpen { render(activate: false) }
        case .removeAfterCopy(let enabled):
            preferences.removeAfterCopy = enabled
        case .shortcut(let enabled):
            configureShortcut(enabled)
        case .login(let enabled):
            configureLogin(enabled)
        }
    }

    private func configureShortcut(_ on: Bool) {
        let ok = shortcut.setEnabled(on)
        preferences.shortcut = on && ok
        if !ok { warn("无法启用快捷键", "⌃⌥B 可能被占用，仍可从菜单栏打开暂存区。") }
    }

    private func configureLogin(_ on: Bool) {
        do {
            let service = SMAppService.mainApp
            if on {
                if service.status == .notRegistered || service.status == .notFound { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else if service.status == .enabled { try service.unregister() }
        } catch { fail(error) }
    }

    @objc private func quit() { NSApp.terminate(nil) }
    private func fail(_ error: Error) {
        DispatchQueue.main.async { [weak self] in self?.warn("Baylet 未能完成操作", error.localizedDescription) }
    }
    private func warn(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
