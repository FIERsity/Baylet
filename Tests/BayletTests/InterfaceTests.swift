import AppKit
import XCTest
import ShelfCore
@testable import Baylet

private final class SimulatedDrop: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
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
        XCTAssertTrue(sender.draggingPasteboard.writeObjects(urls.map { $0 as NSURL }))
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
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let writers = keys.sorted().compactMap { panel.collectionView(panel.fileList, pasteboardWriterForItemAt: $0) }
            XCTAssertTrue(board.writeObjects(writers))
            XCTAssertEqual(Files.read(board).map(\.lastPathComponent), ["海岸.txt", "报告.md"])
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
        XCTAssertTrue(sender.draggingPasteboard.writeObjects([urls[0] as NSURL]))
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
}
