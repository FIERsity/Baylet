import AppKit
import XCTest
import ShelfCore
@testable import Baylet

private struct Peer {
    let nonce = UUID()
    var board: NSPasteboard { NSPasteboard(name: NSPasteboard.Name("BayletTests-" + nonce.uuidString)) }

    @MainActor func run(_ action: String, urls: [URL]) throws {
        let process = Process()
        let products = Bundle(for: InterfaceTests.self).bundleURL.deletingLastPathComponent()
        process.executableURL = products.appendingPathComponent("TransferPeer")
        process.arguments = [action, nonce.uuidString] + urls.map(\.path)
        try process.run()
        let deadline = Date().addingTimeInterval(8)
        while process.isRunning && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        guard !process.isRunning else {
            process.terminate()
            XCTFail("TransferPeer timed out")
            return
        }
        XCTAssertEqual(process.terminationStatus, 0, "TransferPeer \(action)")
    }
}

private final class SimulatedDrop: NSObject, NSDraggingInfo {
    let peer = Peer()
    var draggingPasteboard: NSPasteboard { peer.board }

    var draggingSourceOperationMask: NSDragOperation = [.copy, .move]
    var draggingDestinationWindow: NSWindow?
    var draggingLocation = NSPoint.zero
    var draggedImageLocation = NSPoint.zero
    var draggedImage: NSImage?
    var draggingSource: Any?
    var draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight = .none
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [],
                                for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

final class InterfaceTests: XCTestCase {
    @MainActor private func fixture() throws -> (NSScreen, URL, [URL]) {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let urls = try ["海岸.txt", "报告.md", "素材", "山湖.csv", "预算.tsv", "笔记.txt"].map { name in
            let url = dir.appendingPathComponent(name)
            if name == "素材" { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
            else { try Data("test".utf8).write(to: url) }
            return url
        }
        return (screen, dir, urls)
    }

    @MainActor private func snapshot(_ view: NSView, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["BAYLET_TEST_RENDER"] else { return }
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(
            to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
    }

    @MainActor func testIncomingDragAndCancellation() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try Shelf(directory: dir)
        let band = try XCTUnwrap(Edge.right.activationBand(screen: screen.frame, others: []))
        let edge = EdgeShelf(screen: screen, edge: .right, band: band)
        edge.panel.alphaValue = 0
        edge.received = { urls in
            do { try index.add(urls); return true } catch { return false }
        }
        let drop = try XCTUnwrap(edge.panel.contentView as? DropSurface)
        let sender = SimulatedDrop()
        defer { sender.draggingPasteboard.releaseGlobally(); edge.panel.orderOut(nil) }
        sender.draggingDestinationWindow = edge.panel
        edge.update([], hidden: false)
        XCTAssertFalse(edge.panel.isVisible)
        edge.arm()
        XCTAssertEqual(edge.panel.frame.width, 28)
        sender.draggingPasteboard.setString("Text only", forType: .string)
        XCTAssertEqual(drop.draggingEntered(sender), [])
        sender.draggingPasteboard.clearContents()
        try sender.peer.run("offer", urls: urls)
        sender.draggingSourceOperationMask = .move
        XCTAssertEqual(drop.draggingEntered(sender), [])
        sender.draggingSourceOperationMask = .copy
        sender.draggingSource = drop
        XCTAssertEqual(drop.draggingEntered(sender), [])
        sender.draggingSource = nil
        XCTAssertEqual(drop.draggingEntered(sender), .copy)
        XCTAssertTrue(edge.receiving)
        drop.draggingExited(sender)
        XCTAssertFalse(edge.receiving)
        XCTAssertTrue(index.entries.isEmpty)
        XCTAssertEqual(drop.draggingEntered(sender), .copy)
        XCTAssertTrue(drop.prepareForDragOperation(sender))
        XCTAssertTrue(drop.performDragOperation(sender))
        drop.draggingEnded(sender)
        XCTAssertEqual(index.entries.count, 6)
        edge.update(index.entries, hidden: false)
        XCTAssertEqual(edge.panel.frame.width, 11)
        edge.arm()
        edge.presentBall(at: band.midY)
        try snapshot(drop, "ball")
        edge.disarm()
        XCTAssertFalse(edge.receiving)
    }

    @MainActor func testScrollAndSelectionAfterChangingView() throws {
        let (screen, dir, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try Shelf(directory: dir)
        let urls = try (1...36).map { number -> URL in
            let url = dir.appendingPathComponent("A very long name for testing scroll and selection " + String(number) + ".txt")
            try Data("test".utf8).write(to: url)
            return url
        }
        try index.add(urls)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        panel.isGrid = false
        panel.present(index.entries, on: screen, at: screen.frame.minY, edge: .left)
        panel.fileList.selectionIndexPaths = [IndexPath(item: 35, section: 0)]
        panel.isGrid = true
        panel.present(index.entries, on: screen, at: screen.frame.maxY, edge: .left)
        panel.drop.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.selectedIDs, Set([index.entries[35].id]))
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame))
        XCTAssertGreaterThan(panel.flow.collectionViewContentSize.height, panel.frame.height)
    }

    @MainActor func testRetilingKeepsTheCurrentFileVisibleAndLabelsPaired() async throws {
        let (screen, dir, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = try Shelf(directory: dir)
        let files = try (1...51).map { i in
            let url = dir.appendingPathComponent("Item \(i).txt")
            try Data("Record \(i)".utf8).write(to: url)
            return url
        }
        try shelf.add(files)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss(animated: false) }
        let list = panel.fileList
        panel.present(shelf.entries, on: screen, at: screen.visibleFrame.midY, edge: .right)
        for index in [18, 33, 12, 0, 21, 3] {
            let path = IndexPath(item: index, section: 0)
            list.scrollToItems(at: [path], scrollPosition: .top)
            panel.drop.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertTrue(list.indexPathsForVisibleItems().contains(path))
            panel.isGrid.toggle()
            panel.present(shelf.entries, on: screen, at: screen.visibleFrame.midY, edge: .right)
            panel.drop.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
            let visible = list.indexPathsForVisibleItems()
            XCTAssertTrue(visible.contains(path), "Missing \(index), showing \(visible.map(\.item).sorted())")
            for item in visible {
                let cell = try XCTUnwrap(list.item(at: item))
                let expected = files[item.item]
                let labels = cell.view.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
                XCTAssertTrue(labels.contains { $0.stringValue == expected.lastPathComponent })
                XCTAssertEqual(cell.view.toolTip, expected.path)
                let icons = cell.view.subviews.compactMap { $0 as? FileIcon }
                XCTAssertEqual(icons.count, 1)
                XCTAssertEqual(icons.first?.frame.width, panel.isGrid ? 54 : 26)
                XCTAssertTrue(labels.allSatisfy { cell.view.bounds.contains($0.frame) })
            }
        }
    }

    @MainActor func testViewsAndOutgoingFiles() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try Shelf(directory: dir)
        try index.add(urls)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        panel.present([], on: screen, at: screen.frame.midY, edge: .right)
        try snapshot(panel.drop, "empty")
        for grid in [false, true] {
            panel.isGrid = grid
            panel.present(index.entries, on: screen, at: screen.frame.midY, edge: .right)
            panel.drop.layoutSubtreeIfNeeded()
            XCTAssertEqual(panel.fileList.numberOfItems(inSection: 0), 6)
            let first = try XCTUnwrap(panel.flow.layoutAttributesForItem(at: IndexPath(item: 0, section: 0)))
            let next = try XCTUnwrap(panel.flow.layoutAttributesForItem(at: IndexPath(item: 1, section: 0)))
            XCTAssertEqual(first.frame.minY == next.frame.minY, grid)
            XCTAssertGreaterThan(first.frame.width, 80)
            let keys: Set<IndexPath> = [IndexPath(item: 0, section: 0), IndexPath(item: 1, section: 0)]
            panel.fileList.selectionIndexPaths = keys
            XCTAssertEqual(panel.selectedURLs.count, 2)
            let peer = Peer()
            let board = peer.board
            defer { board.releaseGlobally() }
            let writers = keys.sorted().compactMap { panel.collectionView(panel.fileList, pasteboardWriterForItemAt: $0) }
            XCTAssertTrue(board.writeObjects(writers))
            try peer.run("verify", urls: Array(urls.prefix(2)))
            panel.fileList.selectionIndexPaths = []
            try snapshot(panel.drop, grid ? "grid" : "list")
        }
        XCTAssertEqual(index.entries.count, 6)
    }

    @MainActor func testExportCancellationAndTransferAcknowledgeOnce() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = try Shelf(directory: dir)
        try shelf.add(urls)
        let panel = ShelfPanel()
        defer { panel.dismiss() }
        panel.alphaValue = 0
        panel.present(shelf.entries, on: screen, at: screen.frame.midY, edge: .left)
        let sent = Set(shelf.entries.prefix(2).map(\.id))
        panel.focus(sent)
        var acknowledgements = [Set<UUID>]()
        panel.didCopy = { acknowledgements.append($0) }
        panel.beginExport(sent)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.isExporting)
        panel.finishExport([])
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isExporting)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(acknowledgements.isEmpty)
        XCTAssertEqual(panel.selectedIDs, sent)
        panel.beginExport(sent)
        panel.finishExport(.copy)
        panel.finishExport(.copy)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(acknowledgements, [sent])
        XCTAssertEqual(shelf.entries.count, 6)
        XCTAssertTrue(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @MainActor func testStackAllOrNothingAndRelink() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = try Shelf(directory: dir)
        try shelf.add(urls)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        panel.present(shelf.entries, on: screen, at: screen.frame.midY, edge: .right)
        _ = panel.handle.accessibilityPerformPress()
        XCTAssertEqual(panel.selectedURLs.count, 6)
        XCTAssertEqual(ExportBatch(panel.selectedEntries)?.files.count, 6)
        try FileManager.default.removeItem(at: urls[0])
        XCTAssertNil(ExportBatch(panel.selectedEntries))
        panel.focus([shelf.entries[0].id])
        XCTAssertTrue(panel.itemMenu().items.contains { $0.title == "重新定位原件…" })
        var repairID: UUID?
        panel.repair = { repairID = $0.id }
        panel.repairSelected()
        XCTAssertEqual(repairID, shelf.entries[0].id)
        panel.indicateMissing()
        XCTAssertTrue(panel.handle.isHidden)
    }

    @MainActor func testModifierChangesAndCancelledTransfers() throws {
        let (_, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let surface = DropSurface(frame: .zero)
        let sender = SimulatedDrop()
        defer { sender.draggingPasteboard.releaseGlobally() }
        try sender.peer.run("offer", urls: [urls[0]])
        var shown = 0, hidden = 0, total = 0
        surface.enter = { _ in shown += 1 }
        surface.leave = { hidden += 1 }
        surface.receive = { files in total += files.count; return true }
        XCTAssertEqual(surface.draggingEntered(sender), .copy)
        XCTAssertEqual(surface.draggingUpdated(sender), .copy)
        XCTAssertEqual(shown, 1)
        sender.draggingSourceOperationMask = .move
        XCTAssertEqual(surface.draggingUpdated(sender), [])
        XCTAssertEqual(hidden, 1)
        XCTAssertFalse(surface.prepareForDragOperation(sender))
        XCTAssertFalse(surface.performDragOperation(sender))
        XCTAssertEqual(total, 0)
        sender.draggingSourceOperationMask = .copy
        XCTAssertEqual(surface.draggingUpdated(sender), .copy)
        XCTAssertEqual(shown, 2)
        XCTAssertTrue(surface.performDragOperation(sender))
        surface.draggingEnded(sender)
        XCTAssertEqual(hidden, 2)
        XCTAssertEqual(total, 1)
    }

    @MainActor func testDropResetAndLateExitCannotDismissNewSession() throws {
        let (_, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = DropSurface(frame: .zero)
        let a = SimulatedDrop(), b = SimulatedDrop()
        defer { a.draggingPasteboard.releaseGlobally(); b.draggingPasteboard.releaseGlobally() }
        try a.peer.run("offer", urls: [urls[0]])
        try b.peer.run("offer", urls: [urls[1]])
        b.draggingSequenceNumber = 2
        var enters = 0, exits = 0
        target.enter = { _ in enters += 1 }
        target.leave = { exits += 1 }
        XCTAssertEqual(target.draggingEntered(a), .copy)
        target.resetDrag()
        target.resetDrag()
        XCTAssertEqual(target.draggingEntered(b), .copy)
        target.draggingExited(a)
        XCTAssertEqual(enters, 2)
        XCTAssertEqual(exits, 1)
        target.draggingExited(b)
        XCTAssertEqual(exits, 2)
    }

    @MainActor func testDuplicateFilenamesShowContextInBothModesAndDismissClearsSelection() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = try Shelf(directory: dir)
        let other = urls[2].appendingPathComponent(urls[0].lastPathComponent)
        try Data("second".utf8).write(to: other)
        let ids = try shelf.add([other, urls[0], urls[1]])
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        for grid in [true, false] {
            panel.isGrid = grid
            panel.present(shelf.entries, on: screen, at: screen.frame.midY, edge: .right)
            panel.drop.layoutSubtreeIfNeeded()
            let index = IndexPath(item: 0, section: 0)
            let cell = try XCTUnwrap(panel.fileList.item(at: index))
            let labels = cell.view.subviews.compactMap { $0 as? NSTextField }
            XCTAssertTrue(labels.contains { $0.stringValue == "素材" })
            XCTAssertTrue(labels.allSatisfy { cell.view.bounds.contains($0.frame) })
            XCTAssertNil(panel.folderHints[ids[2]])
            panel.focus([ids[0]])
            XCTAssertEqual(panel.selectedIDs, Set([ids[0]]))
            panel.dismiss()
            XCTAssertTrue(panel.selectedIDs.isEmpty)
        }
    }

    @MainActor func testEmptyHintTracksEdgeAndKeyboardOpensTheRightSelection() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = try Shelf(directory: dir)
        let ids = try shelf.add(urls)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        func text(_ view: NSView) -> [String] {
            view.subviews.compactMap { ($0 as? NSTextField)?.stringValue } + view.subviews.flatMap { text($0) }
        }
        for edge in [Edge.left, .right] {
            panel.present([], on: screen, at: screen.frame.midY, edge: edge)
            XCTAssertTrue(text(panel.drop).contains(edge == .left ? "将文件拖到屏幕左边缘" : "将文件拖到屏幕右边缘"))
        }
        panel.bothEdges = true
        panel.present([], on: screen, at: screen.frame.midY, edge: .left)
        XCTAssertTrue(text(panel.drop).contains("将文件拖到屏幕左边缘或右边缘"))
        panel.present(shelf.entries, on: screen, at: screen.frame.midY, edge: .right)
        func command(_ key: String) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
            return panel.performKeyEquivalent(with: event)
        }
        var settingsRequested = false
        panel.showSettings = { settingsRequested = true }
        XCTAssertTrue(try command(","))
        XCTAssertTrue(settingsRequested)
        XCTAssertTrue(try command("a"))
        XCTAssertEqual(panel.selectedIDs, Set(ids))
        var restored = false
        panel.undoRemoval = { restored = true }
        XCTAssertTrue(try command("z"))
        XCTAssertTrue(restored)
        XCTAssertTrue(try command("w"))
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testIndependentCopyOfferedOnlyForOneAvailableFile() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = try Shelf(directory: dir)
        let ids = try shelf.add(urls)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        panel.present(shelf.entries, on: screen, at: screen.frame.midY, edge: .right)
        func offersCopy() -> Bool { panel.itemMenu().items.contains { $0.title == "保留独立副本…" } }
        var chosen: UUID?
        panel.keepCopy = { chosen = $0.id }
        panel.focus([ids[0], ids[1]])
        XCTAssertFalse(offersCopy())
        panel.copySelected()
        XCTAssertNil(chosen)
        panel.focus([ids[2]])
        XCTAssertFalse(offersCopy())
        panel.focus([ids[0]])
        XCTAssertTrue(offersCopy())
        panel.copySelected()
        XCTAssertEqual(chosen, ids[0])
        try FileManager.default.removeItem(at: urls[0])
        XCTAssertFalse(offersCopy())
    }

    @MainActor func testBackgroundActivityReturnsCopyAndHonorsEarlyCancellation() async throws {
        let (_, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let job = CopyActivity(source: urls[0], directory: urls[2])
        let output = try await job.run()
        XCTAssertEqual(try Data(contentsOf: output), try Data(contentsOf: urls[0]))
        let cancel = CopyActivity(source: urls[1], directory: urls[2])
        cancel.cancel()
        do {
            _ = try await cancel.run()
            XCTFail("Cancelled copy must not start")
        } catch is CancellationError { }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: urls[2].path).count, 1)
    }

    @MainActor func testDropsOnBothSidesShareRecordsAndChooseNearestGrip() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let index = try Shelf(directory: dir)
        let sides = try EdgeMode.both.enabledEdges.map { edge in
            let band = try XCTUnwrap(edge.activationBands(screen: screen.frame, visible: screen.visibleFrame,
                                                          others: []).first)
            let side = EdgeShelf(screen: screen, edge: edge, band: band, height: .middle)
            side.panel.alphaValue = 0
            side.panel.ignoresMouseEvents = true
            side.received = { urls in (try? index.add(urls)) != nil }
            return side
        }
        defer { sides.forEach { $0.panel.orderOut(nil) } }
        for (i, side) in sides.enumerated() {
            XCTAssertEqual(side.anchor, side.band.midY.rounded())
            let location = NSPoint(x: side.band.midX, y: side.band.midY)
            XCTAssertTrue(EdgeShelf.nearest(in: sides, to: location) === side)
            let sender = SimulatedDrop()
            defer { sender.draggingPasteboard.releaseGlobally() }
            try sender.peer.run("offer", urls: [urls[i]])
            let drop = try XCTUnwrap(side.panel.contentView as? DropSurface)
            side.arm()
            sender.draggingDestinationWindow = side.panel
            sender.draggingLocation = side.panel.convertPoint(fromScreen: location)
            XCTAssertEqual(drop.draggingEntered(sender), .copy)
            XCTAssertTrue(side.receiving)
            XCTAssertTrue(side.panel.frame.contains(location))
            XCTAssertTrue(drop.performDragOperation(sender))
            XCTAssertFalse(side.receiving)
            XCTAssertEqual(index.entries.count, i + 1)
            for peer in sides {
                peer.update(index.entries, hidden: false)
                XCTAssertEqual(peer.panel.frame.width, 11)
                if peer.edge == .left { XCTAssertEqual(peer.panel.frame.minX, peer.band.minX) }
                else { XCTAssertEqual(peer.panel.frame.maxX, peer.band.maxX) }
                let view = try XCTUnwrap(peer.panel.contentView)
                let hover = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
                    modifierFlags: [], timestamp: 0, windowNumber: peer.panel.windowNumber,
                    context: nil, eventNumber: 1, trackingNumber: 1, userData: nil))
                view.mouseEntered(with: hover)
                XCTAssertEqual(peer.panel.frame.width, 34)
                view.mouseExited(with: hover)
                XCTAssertEqual(peer.panel.frame.width, 11)
            }
        }
        XCTAssertEqual(Set(index.entries.compactMap { $0.resolve()?.lastPathComponent }),
                       Set(urls.prefix(2).map(\.lastPathComponent)))
        sides[0].update(index.entries, hidden: true)
        XCTAssertFalse(sides[0].panel.isVisible)
        XCTAssertTrue(sides[1].panel.isVisible)
        XCTAssertNil(EdgeShelf.nearest(in: [], to: .zero))
    }

    @MainActor func testBallFollowsEachUpdateWithoutMovingTheReceiver() throws {
        let (screen, dir, urls) = try fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        for edge in [Edge.left, .right] {
            let band = try XCTUnwrap(edge.activationBands(screen: screen.frame,
                                                          visible: screen.visibleFrame, others: []).first)
            let side = EdgeShelf(screen: screen, edge: edge, band: band)
            side.panel.alphaValue = 0
            side.panel.ignoresMouseEvents = true
            let drop = try XCTUnwrap(side.panel.contentView as? DropSurface)
            let sender = SimulatedDrop()
            defer { side.retire(); sender.draggingPasteboard.releaseGlobally() }
            try sender.peer.run("offer", urls: [urls[0]])
            sender.draggingDestinationWindow = side.panel
            side.arm()
            sender.draggingLocation = side.panel.convertPoint(fromScreen: NSPoint(x: band.midX, y: band.midY))
            XCTAssertEqual(drop.draggingEntered(sender), .copy)
            let target = side.panel.frame
            XCTAssertEqual(target, edge.receiver(in: band))
            XCTAssertTrue(side.bubblePanel.ignoresMouseEvents)
            let center = side.bubblePanel.frame.midY
            for dy in [12, 45, -14, 49, -28, 0] {
                let location = NSPoint(x: band.midX, y: band.midY + CGFloat(dy))
                sender.draggingLocation = side.panel.convertPoint(fromScreen: location)
                XCTAssertEqual(drop.draggingUpdated(sender), .copy)
                XCTAssertEqual(side.panel.frame, target)
                XCTAssertEqual(side.bubblePanel.frame.midY, center + CGFloat(dy), accuracy: 1)
            }
            drop.draggingExited(sender)
            XCTAssertFalse(side.receiving)
            XCTAssertFalse(side.bubblePanel.isVisible)
            XCTAssertEqual(side.panel.frame, band)
            side.disarm()
            XCTAssertFalse(side.panel.isVisible)
        }
    }
}
