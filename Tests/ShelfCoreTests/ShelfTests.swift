import CoreGraphics
import XCTest
@testable import ShelfCore

final class ShelfTests: XCTestCase {
    var root: URL!
    var folder: URL!
    var first: URL!
    var second: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        folder = root.appendingPathComponent("暂存")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        first = root.appendingPathComponent("小泊 1.txt")
        second = root.appendingPathComponent("2.pdf")
        try Data("Original".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testRoundTripOrderDeduplicationAndClear() throws {
        let index = try Shelf(directory: folder)
        try index.add([first, second, first])
        XCTAssertEqual(index.entries.map(\.lastURL.lastPathComponent), ["小泊 1.txt","2.pdf"])
        let id = index.entries[1].id
        try index.add([second])
        let reopened = try Shelf(directory: folder)
        XCTAssertEqual(reopened.entries.count, 2)
        XCTAssertEqual(reopened.entries.first?.id, id)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(reopened.entries.last?.resolve())), Data("Original".utf8))
        try reopened.remove([id])
        try reopened.remove(Set(reopened.entries.map(\.id)))
        XCTAssertTrue(try Shelf(directory: folder).entries.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: second), Data("two".utf8))
    }

    func testFolderReference() throws {
        let index = try Shelf(directory: folder)
        let dir = root.appendingPathComponent("项目", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try index.add([dir])
        XCTAssertEqual(index.entries.first?.resolve()?.lastPathComponent, "项目")
    }

    func testReopenAfterRename() throws {
        let index = try Shelf(directory: folder)
        try index.add([first])
        try FileManager.default.moveItem(at: first, to: root.appendingPathComponent("retitled.txt"))
        let reopened = try Shelf(directory: folder)
        try reopened.refresh()
        XCTAssertEqual(reopened.entries.first?.resolve()?.lastPathComponent, "retitled.txt")
        XCTAssertEqual(reopened.entries.first?.lastURL.lastPathComponent, "retitled.txt")
    }

    func testMissingOriginalRemainsRemovable() throws {
        let index = try Shelf(directory: folder)
        try index.add([first])
        try FileManager.default.removeItem(at: first)
        try index.refresh()
        XCTAssertEqual(index.entries.count, 1)
        XCTAssertNil(index.entries.first?.resolve())
        try index.remove(Set(index.entries.map(\.id)))
        XCTAssertTrue(index.entries.isEmpty)
    }

    func testFailedDropDoesNotPartiallyCommit() throws {
        let index = try Shelf(directory: folder)
        try index.add([first])
        XCTAssertThrowsError(try index.add([second, root.appendingPathComponent("gone")]))
        XCTAssertThrowsError(try index.add([URL(string:"https://example.org")!]))
        XCTAssertEqual(index.entries.count, 1)
        XCTAssertEqual(index.entries, try Shelf(directory: folder).entries)
    }

    func testCorruptIndexIsPreserved() throws {
        let file = folder.appendingPathComponent("shelf-v1.json")
        let bytes = Data("unreadable".utf8)
        try bytes.write(to: file)
        XCTAssertThrowsError(try Shelf(directory: folder))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testDisplayEdges() {
        let a = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let b = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertNil(Edge.right.activationBand(screen: a, others: [b]))
        XCTAssertNil(Edge.left.activationBand(screen: b, others: [a]))
        XCTAssertEqual(Edge.left.activationBand(screen: a, others: [b])?.minX, -1440)
        XCTAssertEqual(Edge.right.activationBand(screen: b, others: [a])?.maxX, b.maxX)
        XCTAssertEqual(Edge.right.activationBand(screen: a, others: [b.offsetBy(dx: 0, dy: 500)])?.maxY, 500)
        for edge in [Edge.left, .right] {
            for anchor in [-100.0, 700.0, 1900.0] {
                XCTAssertTrue(a.contains(edge.panel(size: CGSize(width:340, height:500), in:a, at:anchor)))
            }
        }
    }
}
