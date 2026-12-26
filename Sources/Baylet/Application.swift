import AppKit
import ServiceManagement
import ShelfCore

@MainActor
final class Application: NSObject, NSApplicationDelegate {
    private let defaults = UserDefaults.standard
    private let shortcut = Shortcut()
    private var shelf: Shelf!
    private let popover = ShelfPanel()
    private var status: NSStatusItem!
    private var edges: [EdgeShelf] = []
    private weak var current: EdgeShelf?
    private var pointerMonitor: Any?
    private var releaseWatch: Timer?
    private var gesture: DragIntent?
    private var dragBoard: NSPasteboard { NSPasteboard(name: .drag) }
    private let preferences = ShelfPreferences(defaults: .standard)
    private var settings: SettingsWindow?
    private var usingDialogs = false
    private var copyActivity: CopyActivity?
    private var quittingAfterCopy = false
    private var refreshTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
            // Each signed build uses its own support folder. Test bundles have
            // a separate bundle name and never open the user's production shelf.
            let bundleName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Baylet"
            let folder = bundleName.hasPrefix("Baylet-QA-") ? (bundleName as NSString).lastPathComponent : "Baylet"
            shelf = try Shelf(directory: dir.appendingPathComponent(folder, isDirectory: true))
        } catch {
            warn("无法打开暂存记录", "现有记录已保留。\n\(error.localizedDescription)")
            NSApp.terminate(nil)
            return
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = status.button {
            let icon = symbol("tray", "Baylet")
            icon.isTemplate = true
            button.image = icon
            button.target = self
            button.action = #selector(statusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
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
        shortcut.press = { [weak self] in self?.toggle() }
        if preferences.shortcut { configureShortcut(true) }
        rebuild()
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let copyActivity else { return .terminateNow }
        quittingAfterCopy = true
        copyActivity.cancel()
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTask?.cancel()
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        releaseWatch?.invalidate()
        _ = shortcut.setEnabled(false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if shelf != nil { show(on: nil) }
        return true
    }

    @objc private func rebuild() {
        popover.dismiss()
        stopWatching()
        edges.forEach { $0.panel.orderOut(nil) }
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
                side.clicked = { [weak self, weak side] in self?.show(on: side) }
                side.options = { [weak self] in self?.options($0) }
                side.received = { [weak self] in self?.add($0) ?? false }
                edges.append(side)
            }
        }
        syncEdges()
    }

    private func syncEdges() {
        edges.forEach { $0.update(shelf.entries, hidden: popover.isVisible && $0 === current) }
        status?.button?.toolTip = "Baylet · \(shelf.entries.count) 项\n点按打开 · 右键查看选项"
        let name = shelf.entries.isEmpty ? "tray" : "tray.full"
        let icon = symbol(name, "Baylet")
        icon.isTemplate = true
        status?.button?.image = icon
    }

    private func observePointer(_ event: NSEvent) {
        guard !popover.isExporting, !usingDialogs else { return }
        if event.type == .leftMouseUp { scheduleEnd(); return }
        let dragged = event.type == .leftMouseDragged
        if !dragged, popover.isVisible, !popover.showingPreview { popover.dismiss() }
        guard dragged || event.type == .leftMouseDown else { return }
        if !dragged || releaseWatch?.isValid != true {
            stopWatching()
            gesture = DragIntent(start: NSEvent.mouseLocation, change: dragBoard.changeCount, alreadyDragging: dragged)
            // The source can consume further mouse events. Follow the physical
            // button only during this gesture, without keeping an idle poller.
            let watch = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.followDrag() }
            }
            watch.tolerance = 0.004
            releaseWatch = watch
            RunLoop.main.add(watch, forMode: .common)
        }
        if dragged { followDrag() }
    }

    private func followDrag() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else { scheduleEnd(); return }
        guard var intent = gesture else { return }
        let location = NSEvent.mouseLocation
        for side in edges where !side.receiving {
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
        guard let episode = releaseWatch, episode.isValid else { return }
        episode.invalidate()
        if !edges.contains(where: { $0.receiving }) {
            stopWatching()
            return
        }
        // Keep an accepted destination alive until AppKit has delivered the drop.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.releaseWatch === episode else { return }
            self.stopWatching()
        }
    }

    private func stopWatching() {
        gesture = nil
        releaseWatch?.invalidate()
        releaseWatch = nil
        edges.forEach { $0.disarm() }
    }

    @objc private func statusClick(_ button: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            options(button)
        } else { toggle() }
    }

    @objc private func toggle() {
        if popover.isVisible { popover.dismiss() }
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
                    if self.popover.isVisible && !self.popover.showingPreview && !self.usingDialogs {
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
            if popover.isVisible {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.popover.isVisible else { return }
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
            if popover.isVisible {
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
        menu.action(popover.isVisible ? "收起暂存区" : "打开暂存区", self, #selector(toggle), symbol: "tray")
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
        if !popover.isVisible { show(on: nil) }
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
                if self.popover.isVisible { self.popover.notify("已取消复制") }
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
            if popover.isVisible, !popover.isExporting, !popover.showingPreview, !usingDialogs, !quittingAfterCopy {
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
        if accepted, add(panel.urls), !popover.isVisible { show(on: nil) }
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
            if popover.isVisible { render(activate: false) }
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
