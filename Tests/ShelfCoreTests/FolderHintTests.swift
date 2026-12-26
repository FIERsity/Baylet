import XCTest
@testable import ShelfCore

final class FolderHintTests: XCTestCase {
    func testOnlyCommonNamesGainShortestDistinctFolderSuffix() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shelf = try Shelf(directory: base)
        defer { try? FileManager.default.removeItem(at: base) }
        let paths = ["海岸/素材/原图.png", "森林/素材/原图.png", "存档/备选/原图.png", "海岸/笔记.txt"]
        let urls = try paths.map { path in
            let url = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
            return url
        }
        let ids = try shelf.add(urls)
        XCTAssertEqual(FolderHints.forEntries(shelf.entries), [ids[0]: "海岸 › 素材", ids[1]: "森林 › 素材", ids[2]: "备选"])
        try shelf.remove([ids[0]])
        XCTAssertEqual(FolderHints.forEntries(shelf.entries), [ids[1]: "素材", ids[2]: "备选"])
        try shelf.remove([ids[1]])
        XCTAssertTrue(FolderHints.forEntries(shelf.entries).isEmpty)
        XCTAssertEqual(try shelf.undoRemoval(), Set([ids[1]]))
        let restored = try Shelf(directory: base)
        XCTAssertEqual(FolderHints.forEntries(restored.entries).count, 2)
        for (index, url) in urls.enumerated() { XCTAssertEqual(try Data(contentsOf: url), Data(paths[index].utf8)) }
    }

    func testSameNamesSurviveOfflineAndRenames() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shelf = try Shelf(directory: base)
        defer { try? FileManager.default.removeItem(at: base) }
        let names = ["初稿", "终稿"]
        let urls = try names.map { name in
            let parent = base.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let file = parent.appendingPathComponent("模版.pdf")
            try Data(name.utf8).write(to: file)
            return file
        }
        let ids = try shelf.add(urls)
        try FileManager.default.removeItem(at: urls[0])
        try shelf.refresh()
        XCTAssertEqual(FolderHints.forEntries(shelf.entries), [ids[0]: names[0], ids[1]: names[1]])
        try FileManager.default.moveItem(at: urls[1], to: base.appendingPathComponent("新模版.pdf"))
        try shelf.refresh()
        XCTAssertTrue(FolderHints.forEntries(shelf.entries).isEmpty)
    }
}
