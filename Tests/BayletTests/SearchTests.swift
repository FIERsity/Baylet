import AppKit
import XCTest
import ShelfCore
@testable import Baylet

final class SearchTests: XCTestCase {
    private var root: URL!
    private var shelf: Shelf!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        shelf = try Shelf(directory: root)
        let items = try ["图册/海岸.png", "初稿/Café.PDF", "终稿/Café.PDF", "图册/山湖.png", "合同/预算.txt"].map { path in
            let item = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("sample".utf8).write(to: item)
            return item
        }
        try shelf.add(items)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testFilenameAndEnclosingFolderMatchWithoutOpeningFiles() throws {
        let original = shelf.entries
        try FileManager.default.removeItem(at: original[1].lastURL)
        let search = ShelfSearch(original)
        XCTAssertEqual(search.matches(" \n  "), original)
        XCTAssertEqual(search.matches("  cafe   pdF 初稿 "), [original[1]])
        XCTAssertEqual(search.matches("café"), [original[1], original[2]])
        XCTAssertEqual(search.matches("图册 pnG"), [original[0], original[3]])
        XCTAssertEqual(search.matches("sample"), [])
        XCTAssertEqual(search.matches(root.lastPathComponent), [])
        XCTAssertEqual(try Shelf(directory: root).entries, original)
    }

    @MainActor private func key(_ panel: ShelfPanel, _ key: String, code: UInt16 = 0) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: code == 53 ? [] : [.command], timestamp: 0, windowNumber: panel.windowNumber,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
        XCTAssertTrue(panel.performKeyEquivalent(with: event))
    }

    @MainActor func testFindOnlyExportsVisibleItemsAndEscapeRestoresAll() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        let all = try XCTUnwrap(shelf).entries
        panel.present(all, on: screen, at: screen.visibleFrame.midY, edge: .right)
        panel.selectAllFiles()
        let size = panel.frame.size
        try key(panel, "f")
        XCTAssertTrue(panel.isSearching)
        XCTAssertTrue(panel.handle.isHidden)
        XCTAssertNotNil(panel.search.currentEditor())
        try key(panel, "a")
        panel.search.stringValue = "pdf"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.search))
        XCTAssertTrue(panel.selectedIDs.isEmpty)
        XCTAssertEqual(panel.entries, [all[1], all[2]])
        XCTAssertEqual(panel.frame.size, size)
        panel.selectFirstMatch()
        XCTAssertEqual(panel.selectedIDs, [all[1].id])
        try key(panel, "a")
        XCTAssertEqual(ExportBatch(panel.selectedEntries)?.files.count, 2)
        XCTAssertEqual(panel.selectedIDs, Set([all[1].id, all[2].id]))
        try key(panel, "", code: 53)
        XCTAssertFalse(panel.isSearching)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.entries, all)
        XCTAssertTrue(panel.search.stringValue.isEmpty)
        XCTAssertEqual(panel.selectedIDs, Set([all[1].id, all[2].id]))
        try key(panel, "", code: 53)
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testEmptyMatchesNeverExposeHiddenFilesOrPersistBetweenOpens() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = ShelfPanel()
        panel.alphaValue = 0
        defer { panel.dismiss() }
        let all = try XCTUnwrap(shelf).entries
        panel.present(all, on: screen, at: screen.visibleFrame.midY, edge: .right)
        panel.showSearch()
        panel.search.stringValue = "no such file"
        panel.updateResults(keeping: Set(all.map(\.id)))
        XCTAssertTrue(panel.entries.isEmpty)
        panel.selectAllFiles()
        panel.selectFirstMatch()
        XCTAssertTrue(panel.selectedIDs.isEmpty)
        XCTAssertNil(ExportBatch(panel.entries))
        panel.isGrid.toggle()
        panel.present(all, on: screen, at: screen.visibleFrame.midY, edge: .right)
        XCTAssertTrue(panel.isSearching)
        XCTAssertTrue(panel.entries.isEmpty)
        panel.dismiss()
        panel.present(all, on: screen, at: screen.visibleFrame.midY, edge: .right)
        XCTAssertFalse(panel.isSearching)
        XCTAssertEqual(panel.search.stringValue, "")
        XCTAssertEqual(panel.entries, all)
        XCTAssertFalse(panel.handle.isHidden)
        panel.showSearch()
        panel.present([], on: screen, at: screen.visibleFrame.midY, edge: .right)
        XCTAssertFalse(panel.isSearching)
    }
}
