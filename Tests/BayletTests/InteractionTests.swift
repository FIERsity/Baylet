import AppKit
import XCTest
import ShelfCore
@testable import Baylet

final class InteractionTests: XCTestCase {
    @MainActor private func fixture(_ mode: EdgeMode, populated: Bool = true,
                                    statusItem: NSStatusItem? = nil) throws -> Application {
        _ = NSApplication.shared
        let domain = "Baylet-Interaction-" + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defaults.set(mode.rawValue, forKey: "edge")
        let app = Application(defaults: defaults)
        let shelf = try Shelf(directory: directory)
        app.popover.alphaValue = 0
        app.attach(shelf, statusItem: statusItem)
        for side in app.edges {
            side.panel.alphaValue = 0
            side.panel.ignoresMouseEvents = true
        }
        if populated {
            let file = directory.appendingPathComponent("Sample.txt")
            try Data("sample".utf8).write(to: file)
            _ = try shelf.add([file])
            app.edges.forEach { $0.update(shelf.entries, hidden: false) }
        }
        addTeardownBlock {
            UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        return app
    }

    @MainActor private func click(_ side: EdgeShelf, at point: NSPoint, count: Int = 1) throws {
        let window = side.panel
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(window.frame.contains(point))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
            location: window.convertPoint(fromScreen: point), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: count, pressure: 1))
        let surface = try XCTUnwrap(window.contentView)
        let target = try XCTUnwrap(surface.hitTest(surface.convert(event.locationInWindow, from: nil)))
        target.mouseDown(with: event)
    }

    @MainActor private func close(_ app: Application) {
        app.popover.dismiss(animated: false)
        app.applicationWillTerminate(.init(name: NSApplication.willTerminateNotification))
    }

    @MainActor func testSamePointClosesOnSecondClickEvenAfterHover() throws {
        for mode in EdgeMode.allCases {
            let app = try fixture(mode)
            defer { close(app) }
            for side in app.edges {
                let enter = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
                    modifierFlags: [], timestamp: 0, windowNumber: side.panel.windowNumber,
                    context: nil, eventNumber: 1, trackingNumber: 1, userData: nil))
                side.panel.contentView?.mouseEntered(with: enter)
                XCTAssertEqual(side.panel.frame.width, 34)
                let point = NSPoint(x: side.panel.frame.midX, y: side.anchor)
                for cycle in 1...4 {
                    try click(side, at: point, count: cycle * 2 - 1)
                    XCTAssertTrue(app.popover.isOpen)
                    XCTAssertTrue(side.expanded)
                    XCTAssertFalse(app.popover.frame.contains(point))
                    try click(side, at: point, count: cycle * 2)
                    XCTAssertFalse(app.popover.isOpen)
                    XCTAssertFalse(side.expanded)
                }
            }
        }
    }

    @MainActor func testOppositeSideMovesTheSamePanelAndPreservesSelection() throws {
        let app = try fixture(.both)
        defer { close(app) }
        let left = try XCTUnwrap(app.edges.first { $0.edge == .left })
        let right = try XCTUnwrap(app.edges.first { $0.edge == .right })
        try click(left, at: NSPoint(x: left.panel.frame.midX, y: left.anchor))
        app.popover.selectAllFiles()
        let original = app.popover.selectedIDs
        XCTAssertEqual(original.count, 1)
        try click(right, at: NSPoint(x: right.panel.frame.midX, y: right.anchor))
        XCTAssertTrue(app.popover.isOpen)
        XCTAssertFalse(left.expanded)
        XCTAssertTrue(right.expanded)
        XCTAssertEqual(app.popover.selectedIDs, original)
        app.toggle()
        XCTAssertFalse(app.popover.isOpen)
        XCTAssertFalse(right.expanded)
    }

    @MainActor func testMenuBarButtonActionAlternatesAndReflectsNextAction() throws {
        _ = NSApplication.shared
        let tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(tray) }
        let app = try fixture(.left, populated: false, statusItem: tray)
        defer { close(app) }
        let button = try XCTUnwrap(tray.button)
        XCTAssertNotNil(button.image)
        for _ in 0..<2 {
            XCTAssertTrue(button.toolTip?.contains("点按打开") == true)
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
            XCTAssertTrue(app.popover.isOpen)
            XCTAssertTrue(button.toolTip?.contains("点按收起") == true)
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
            XCTAssertFalse(app.popover.isOpen)
        }
    }

    @MainActor func testViewSwitcherStaysInPlaceWhenChangingMode() throws {
        let app = try fixture(.both)
        defer { close(app) }
        for side in app.edges {
            try click(side, at: .init(x: side.panel.frame.midX, y: side.anchor))
            let panel = app.popover
            let top = panel.frame.maxY
            let listHeight = panel.frame.height
            panel.selectAllFiles()
            let selection = panel.selectedIDs
            for next in [true, false, true, false] {
                panel.isGrid = next
                panel.relayout?()
                XCTAssertEqual(panel.frame.maxY, top)
                XCTAssertEqual(panel.frame.height > listHeight, next)
                XCTAssertTrue(side.screen.visibleFrame.contains(panel.frame))
                XCTAssertEqual(panel.selectedIDs, selection)
            }
            panel.dismiss()
        }
    }

    @MainActor func testShortcutTogglesEmptyAndPopulatedShelf() throws {
        for populated in [false, true] {
            let app = try fixture(.both, populated: populated)
            defer { close(app) }
            for _ in 0..<3 {
                app.toggle()
                XCTAssertTrue(app.popover.isOpen)
                let active = try XCTUnwrap(app.edges.first(where: \.expanded))
                XCTAssertTrue(active.panel.isVisible)
                app.toggle()
                XCTAssertFalse(app.popover.isOpen)
                XCTAssertFalse(app.edges.contains(where: \.expanded))
                XCTAssertTrue(app.edges.allSatisfy { $0.panel.isVisible == populated })
            }
        }
    }
}
