import AppKit
import XCTest
import ShelfCore
@testable import Baylet

final class SettingsTests: XCTestCase {
    @MainActor private func fixture() throws -> ShelfPreferences {
        _ = NSApplication.shared
        let domain = "BayletTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        addTeardownBlock { UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain) }
        return ShelfPreferences(defaults: defaults)
    }

    @MainActor func testSettingsReuseExistingPreferencesAndRoundTrip() throws {
        let prefs = try fixture()
        XCTAssertEqual(prefs.edge, .right)
        XCTAssertEqual(prefs.height, .lower)
        XCTAssertFalse(prefs.grid || prefs.removeAfterCopy || prefs.shortcut)
        prefs.defaults.set("left", forKey: "edge")
        prefs.defaults.set(true, forKey: "grid")
        prefs.defaults.set(true, forKey: "removeAfterCopy")
        prefs.defaults.set(true, forKey: "shortcut")
        XCTAssertEqual(prefs.edge, .left)
        XCTAssertTrue(prefs.grid && prefs.removeAfterCopy && prefs.shortcut)
        prefs.edge = .both
        prefs.height = .upper
        let restored = ShelfPreferences(defaults: prefs.defaults)
        XCTAssertEqual(restored.edge, .both)
        XCTAssertEqual(restored.height, .upper)
        XCTAssertTrue(restored.grid && restored.removeAfterCopy && restored.shortcut)
        prefs.defaults.set("unsupported", forKey: "edge")
        prefs.defaults.set("unknown", forKey: "gripHeight")
        XCTAssertEqual(restored.edge, .right)
        XCTAssertEqual(restored.height, .lower)
    }

    @MainActor func testEveryPositionCanBeChosenAndPreviewsFollowSelection() throws {
        let prefs = try fixture()
        let window = SettingsWindow()
        let view = window.pane
        var events: [SettingsChange] = []
        view.onChange = { change in
            events.append(change)
            if case .edge(let mode) = change { prefs.edge = mode }
            if case .height(let height) = change { prefs.height = height }
        }
        view.refresh(prefs, login: .off)
        XCTAssertEqual(view.choices.filter(\.selected).map(\.mode), [.right])
        for button in view.choices {
            button.performClick(nil)
            XCTAssertEqual(events.last, .edge(button.mode))
            for (index, height) in GripHeight.allCases.enumerated() {
                view.heightControl.selectedSegment = index
                XCTAssertTrue(view.heightControl.sendAction(view.heightControl.action, to: view.heightControl.target))
                XCTAssertEqual(events.last, .height(height))
                view.refresh(prefs, login: .off)
                XCTAssertEqual(view.heightControl.selectedSegment, index)
                XCTAssertEqual(view.choices.filter(\.selected).map(\.mode), [button.mode])
            }
        }
        XCTAssertEqual(events.count, 12)
        XCTAssertFalse(prefs.grid || prefs.shortcut || prefs.removeAfterCopy)
    }

    @MainActor func testNativeControlsEmitOnlyTheirOwnChanges() throws {
        let prefs = try fixture()
        let pane = SettingsPane()
        var events: [SettingsChange] = []
        pane.onChange = { events.append($0) }
        pane.refresh(prefs, login: .off)
        XCTAssertTrue(events.isEmpty)
        for control in [pane.removeSwitch, pane.shortcutSwitch, pane.loginSwitch] {
            control.state = .on
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
        }
        pane.viewControl.selectedSegment = 1
        XCTAssertTrue(pane.viewControl.sendAction(pane.viewControl.action, to: pane.viewControl.target))
        XCTAssertEqual(events, [.removeAfterCopy(true), .shortcut(true), .login(true), .grid(true)])
        prefs.grid = true
        prefs.removeAfterCopy = true
        prefs.shortcut = true
        pane.refresh(prefs, login: .on)
        XCTAssertEqual(pane.viewControl.selectedSegment, 1)
        XCTAssertEqual(pane.loginSwitch.state, .on)
        XCTAssertEqual(pane.removeSwitch.state, .on)
        XCTAssertEqual(pane.shortcutSwitch.state, .on)
        pane.refresh(prefs, login: .needsApproval)
        XCTAssertTrue(pane.loginSwitch.isHidden)
        pane.refresh(prefs, login: .off)
        XCTAssertFalse(pane.loginSwitch.isHidden)
        XCTAssertEqual(pane.loginSwitch.state, .off)
        XCTAssertEqual(events.count, 4)
    }

    @MainActor func testWindowCanCloseAndReopenWithoutLosingState() throws {
        let prefs = try fixture()
        let window = SettingsWindow()
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        defer { window.orderOut(nil) }
        prefs.edge = .both
        window.pane.refresh(prefs, login: .off)
        window.orderBack(nil)
        XCTAssertTrue(window.isVisible)
        let commandW = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "w",
            charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
        XCTAssertTrue(window.performKeyEquivalent(with: commandW))
        XCTAssertFalse(window.isVisible)
        window.orderBack(nil)
        XCTAssertEqual(window.pane.choices.filter(\.selected).map(\.mode), [.both])
        window.cancelOperation(nil)
        XCTAssertFalse(window.isVisible)
    }
}
