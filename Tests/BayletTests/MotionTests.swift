import AppKit
import XCTest
import ShelfCore
@testable import Baylet

final class MotionTests: XCTestCase {
    // Keep the test panel off the user's working layer, with a positive alpha
    // so transitions use the screen's real display link.
    @MainActor private func window() throws -> (ShelfPanel, NSScreen) {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = ShelfPanel()
        panel.level = .init(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        panel.alphaValue = 0.001
        panel.ignoresMouseEvents = true
        return (panel, screen)
    }

    @MainActor func testReopenCancelsAnInFlightDismissal() async throws {
        let (panel, screen) = try window()
        defer { panel.dismiss(animated: false) }
        let y = screen.visibleFrame.midY
        var closed = 0
        panel.didClose = { closed += 1 }
        panel.present([], on: screen, at: y, edge: .left)
        try await Task.sleep(for: .milliseconds(330))
        panel.dismiss()
        XCTAssertFalse(panel.isOpen)
        XCTAssertEqual(closed, 1)
        panel.present([], on: screen, at: y, edge: .left)
        XCTAssertTrue(panel.isOpen)
        XCTAssertFalse(panel.isClosing)
        try await Task.sleep(for: .milliseconds(330))
        XCTAssertTrue(panel.isOpen)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(closed, 1)
        panel.dismiss()
        panel.dismiss()
        for _ in 0..<60 where panel.isVisible { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.isClosing)
        XCTAssertEqual(closed, 2)
    }

    @MainActor func testInterruptedTransitionStartsAtCurrentValueAndRetiresOldCompletion() throws {
        let (panel, _) = try window()
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let motion = Motion()
        motion.stop(at: 0.62)
        var frames: [CGFloat] = []
        var completed: [Int] = []
        motion.play(to: 0, duration: 0.25, in: panel, update: { frames.append($0) },
                    completion: { completed.append(1) })
        XCTAssertTrue(motion.running)
        motion.play(to: 1, duration: 0.25, in: panel, update: { frames.append($0) },
                    completion: { completed.append(2) })
        XCTAssertEqual(frames, [0.62, 0.62])
        motion.play(to: 1, duration: 0, in: panel, update: { frames.append($0) },
                    completion: { completed.append(3) })
        XCTAssertFalse(motion.running)
        XCTAssertEqual(motion.value, 1)
        XCTAssertEqual(frames.last, 1)
        XCTAssertEqual(completed, [3])
    }

    @MainActor func testDragTargetHasBackingOnlyDuringDrag() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        for position in [Edge.left, .right] {
            let band = try XCTUnwrap(position.activationBand(screen: screen.frame, others: []))
            let edge = EdgeShelf(screen: screen, edge: position, band: band)
            defer { edge.retire() }
            edge.panel.alphaValue = 0
            edge.panel.ignoresMouseEvents = true
            let surface = try XCTUnwrap(edge.panel.contentView?.layer)
            edge.update([], hidden: false)
            XCTAssertFalse(edge.panel.isVisible)
            edge.arm()
            XCTAssertGreaterThan(surface.backgroundColor?.alpha ?? 0, 0)
            XCTAssertLessThan(surface.backgroundColor?.alpha ?? 1, 0.01)
            edge.presentBall(at: band.midY)
            XCTAssertEqual(edge.panel.frame, position.receiver(in: band))
            XCTAssertTrue(edge.bubblePanel.ignoresMouseEvents)
            edge.disarm()
            XCTAssertNil(surface.backgroundColor)
            XCTAssertFalse(edge.panel.isVisible)
            XCTAssertFalse(edge.bubblePanel.isVisible)
            edge.presentBall(at: band.midY)
            XCTAssertGreaterThan(surface.backgroundColor?.alpha ?? 0, 0)
            (edge.panel.contentView as? DropSurface)?.leave?()
            XCTAssertNil(surface.backgroundColor)
            XCTAssertFalse(edge.panel.isVisible)
        }
    }

    @MainActor func testFilePreviewsReflectChangedMissingAndRelinkedFiles() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shelf = try Shelf(directory: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("First.txt")
        let replacement = dir.appendingPathComponent("Other.txt")
        try Data([13]).write(to: file)
        try Data([42]).write(to: replacement)
        try shelf.add([file])
        let entry = try XCTUnwrap(shelf.entries.first)
        let cache = PreviewCache()
        let first = await cache.load(entry)
        let loaded = try XCTUnwrap(first)
        XCTAssertEqual(loaded.facts.url?.path, file.path)
        XCTAssertFalse(loaded.facts.thumbnail)
        try Data(repeating: 0, count: 2048).write(to: file)
        let changed = await cache.load(entry)
        XCTAssertNotEqual(loaded.facts.detail, changed?.facts.detail)
        try FileManager.default.removeItem(at: file)
        let missing = await cache.load(entry)
        XCTAssertNil(missing?.facts.url)
        XCTAssertEqual(missing?.facts.detail, "原件不可用")
        try shelf.relink(entry.id, to: replacement)
        let next = try XCTUnwrap(shelf.entries.first)
        XCTAssertNil(cache.preview(for: next))
        let updated = await cache.load(next)
        XCTAssertEqual(updated?.facts.url?.path, replacement.path)
        XCTAssertNil(cache.preview(for: entry))
        cache.remove([entry.id])
        XCTAssertNil(cache.preview(for: next))
    }
}
