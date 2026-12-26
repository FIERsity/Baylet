import Foundation
import XCTest
@testable import ShelfCore

final class RecoveryTests: XCTestCase {
    private var root: URL!
    private var files: [URL]!
    private var shelf: Shelf!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Baylet-" + UUID().uuidString)
        shelf = try Shelf(directory: root)
        files = try ["一.txt", "二.txt", "三.txt", "四.txt"].map { name in
            let url = root.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            return url
        }
        try shelf.add(Array(files.prefix(3)))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testUndoRestoresOrderAcrossReopenAndDoesNotEditFiles() throws {
        let before = shelf.entries
        let subset = Set([before[0].id, before[2].id])
        try shelf.remove(subset)
        XCTAssertTrue(shelf.canUndoRemoval)
        XCTAssertEqual(shelf.entries.map(\.id), [before[1].id])
        XCTAssertFalse(try Shelf(directory: root).canUndoRemoval)
        XCTAssertEqual(try shelf.undoRemoval(), subset)
        XCTAssertFalse(shelf.canUndoRemoval)
        XCTAssertEqual(try Shelf(directory: root).entries, before)
        for file in files { XCTAssertEqual(try Data(contentsOf: file), Data(file.lastPathComponent.utf8)) }
    }

    func testUndoAfterClearDoesNotDuplicateReaddedFile() throws {
        try shelf.remove(Set(shelf.entries.map(\.id)))
        try shelf.add([files[2], files[3]])
        XCTAssertEqual(try shelf.undoRemoval().count, 2)
        XCTAssertEqual(shelf.entries.count, 4)
        XCTAssertEqual(Set(shelf.entries.map(\.lastURL.lastPathComponent)), Set(files.map(\.lastPathComponent)))
        XCTAssertEqual(try shelf.undoRemoval().count, 0)
    }

    func testRepairMissingReferenceKeepsIDAndReopens() throws {
        let id = shelf.entries[1].id
        try FileManager.default.removeItem(at: files[1])
        XCTAssertThrowsError(try shelf.relink(id, to: files[1]))
        XCTAssertNil(shelf.entries[1].resolve())
        try shelf.relink(id, to: files[3])
        let reopened = try Shelf(directory: root)
        XCTAssertEqual(reopened.entries[1].id, id)
        XCTAssertEqual(reopened.entries[1].resolve()?.lastPathComponent, files[3].lastPathComponent)
        try reopened.relink(id, to: files[0])
        XCTAssertEqual(reopened.entries.count, 2)
        XCTAssertEqual(reopened.entries[0].id, id)
    }

    func testOutdatedBackgroundRefreshCannotRevertAnotherDrop() throws {
        let snapshot = shelf.entries
        let target = root.appendingPathComponent("改名.txt")
        try FileManager.default.moveItem(at: files[0], to: target)
        let refreshed = Shelf.refreshedEntries(snapshot)
        try shelf.add([files[3]])
        XCTAssertFalse(try shelf.applyRefresh(refreshed, replacing: snapshot))
        XCTAssertEqual(shelf.entries[0].lastURL.lastPathComponent, files[3].lastPathComponent)
        try shelf.refresh()
        XCTAssertEqual(shelf.entries[1].lastURL.lastPathComponent, "改名.txt")
    }

    func testRenamedAndReaddedReferenceConvergesToSingleRow() throws {
        let moved = root.appendingPathComponent("new.txt")
        try FileManager.default.moveItem(at: files[0], to: moved)
        try shelf.add([moved])
        try shelf.refresh()
        XCTAssertEqual(shelf.entries.count, 3)
        XCTAssertEqual(shelf.entries.first?.lastURL.lastPathComponent, "new.txt")
    }

    func testDiskFailureLeavesUndoAndMemoryIntact() throws {
        let initial = shelf.entries
        let disk = root.appendingPathComponent("shelf-v1.json")
        try FileManager.default.removeItem(at: disk)
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: false)
        XCTAssertThrowsError(try shelf.remove([initial[0].id]))
        XCTAssertFalse(shelf.canUndoRemoval)
        XCTAssertEqual(shelf.entries, initial)
    }

    func testRejectRemoteFileAuthorityAndKeepExistingIndex() throws {
        let existing = shelf.entries
        let remote = try XCTUnwrap(URL(string:"file://invalid.test/private/file.txt"))
        XCTAssertThrowsError(try shelf.add([files[3], remote]))
        XCTAssertEqual(try Shelf(directory: root).entries, existing)
    }

    func testLegacyIndexWithoutLocalOnlyFlagMigratesOnRefresh() throws {
        struct Legacy: Encodable { let id: UUID; let lastURL: URL; let bookmark: Data }
        let location = root.appendingPathComponent("shelf-v1.json")
        let old = try files.map { url in
            Legacy(id: UUID(), lastURL: url, bookmark: try url.bookmarkData(options: [], includingResourceValuesForKeys:nil, relativeTo:nil))
        }
        try JSONEncoder().encode(old).write(to: location, options: .atomic)
        let upgrade = try Shelf(directory: root)
        XCTAssertEqual(upgrade.entries.map(\.id), old.map(\.id))
        try upgrade.refresh()
        let raw = try Data(contentsOf:location)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:raw) as? [[String:Any]])
        XCTAssertTrue(fields.allSatisfy { $0["localOnly"] as? Bool == true })
        let after = try Shelf(directory:root)
        XCTAssertEqual(after.entries.map(\.id), old.map(\.id))
        XCTAssertEqual(after.entries.compactMap { $0.resolve()?.lastPathComponent }, files.map(\.lastPathComponent))
        try after.refresh()
        XCTAssertEqual(try Data(contentsOf:location),raw)
    }

    func testDuplicateNamesInDifferentFoldersSurviveReopen() throws {
        let same = root.appendingPathComponent("其他")
        try FileManager.default.createDirectory(at: same, withIntermediateDirectories:false)
        let second = same.appendingPathComponent(files[0].lastPathComponent)
        try Data("other copy".utf8).write(to:second)
        try shelf.add([second, files[0], second])
        let check = try Shelf(directory:root)
        XCTAssertEqual(check.entries.count,4)
        let one = try XCTUnwrap(check.entries[0].resolve())
        let two = try XCTUnwrap(check.entries[1].resolve())
        XCTAssertNotEqual(one.path,two.path)
        XCTAssertNotEqual(try Data(contentsOf:one), try Data(contentsOf:two))
    }

    func testLargeSelectionMaintainsOrderAndUndo() throws {
        let sources = try (0..<150).map { i -> URL in
            let url = root.appendingPathComponent("选区 \(i).txt")
            try Data([UInt8(i)]).write(to:url)
            return url
        }
        let ids = try shelf.add(sources + sources)
        XCTAssertEqual(ids.count, sources.count)
        let reopened = try Shelf(directory:root)
        XCTAssertEqual(reopened.entries.prefix(150).map(\.id), ids)
        try reopened.remove(Set(ids))
        XCTAssertEqual(reopened.entries.count,3)
        XCTAssertEqual(try reopened.undoRemoval(),Set(ids))
        XCTAssertEqual(reopened.entries.map(\.id),shelf.entries.map(\.id))
    }
}
