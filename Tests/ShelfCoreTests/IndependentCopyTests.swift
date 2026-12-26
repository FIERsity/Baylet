import Darwin
import XCTest
@testable import ShelfCore

final class IndependentCopyTests: XCTestCase {
    private var root: URL!
    private var destination: URL!
    private var input: URL!
    private let bytes = Data("原件内容，含中文和空格。\n".utf8)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        destination = root.appendingPathComponent("副本", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        input = root.appendingPathComponent("海岸 2026.txt")
        try bytes.write(to: input)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func contents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted()
    }

    func testRoundTripIsIndependentAndPersistsAfterSourceRemoval() throws {
        let shelf = try Shelf(directory: root)
        let id = try XCTUnwrap(shelf.add([input]).first)
        let progress = Progress(totalUnitCount: 1)
        let copy = try IndependentCopy.create(from: input, in: destination, progress: progress)
        XCTAssertEqual(progress.fractionCompleted, 1)
        XCTAssertEqual(try contents(), ["海岸 2026 副本.txt"])
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: input), bytes)
        XCTAssertTrue(try shelf.adoptCopy(id, from: input, at: copy))
        try Data("later".utf8).write(to: input)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        try FileManager.default.removeItem(at: input)
        let reopened = try Shelf(directory: root)
        XCTAssertEqual(reopened.entries[0].id, id)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(reopened.entries[0].resolve())), bytes)
        try reopened.remove([id])
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
    }

    func testExistingFileAndSymlinkDoNotGetReplaced() throws {
        let earlier = destination.appendingPathComponent("海岸 2026 副本.txt")
        let link = destination.appendingPathComponent("海岸 2026 副本 2.txt")
        try Data("earlier".utf8).write(to: earlier)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: input)
        let next = try IndependentCopy.create(from: input, in: destination, progress: Progress())
        XCTAssertEqual(next.lastPathComponent, "海岸 2026 副本 3.txt")
        XCTAssertEqual(try Data(contentsOf: earlier), Data("earlier".utf8))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), input.path)
        XCTAssertEqual(try Data(contentsOf: input), bytes)
        XCTAssertEqual(try Data(contentsOf: next), bytes)
        XCTAssertEqual(try contents().count, 3)
    }

    func testCancellationDuringTransferCleansOnlyTheTemporaryOutput() throws {
        let large = Data(repeating: 0x3d, count: 8 * 1_024 * 1_024)
        try large.write(to: input)
        let progress = Progress(totalUnitCount: Int64(large.count))
        let observation = progress.observe(\.completedUnitCount) { value, _ in
            if value.completedUnitCount > 0 && !value.isFinished { value.cancel() }
        }
        defer { observation.invalidate() }
        XCTAssertThrowsError(try IndependentCopy.create(from: input, in: destination, progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertTrue(progress.isCancelled)
        XCTAssertEqual(try contents(), [])
        XCTAssertEqual(try Data(contentsOf: input), large)
    }

    func testEmptyFilesAndLongNames() throws {
        let blank = root.appendingPathComponent("empty")
        try Data().write(to: blank)
        let copy = try IndependentCopy.create(from: blank, in: destination, progress: Progress())
        XCTAssertEqual(copy.lastPathComponent, "empty 副本")
        XCTAssertEqual(try Data(contentsOf: copy), Data())
        let longName = root.appendingPathComponent(String(repeating: "山", count: 83) + ".txt")
        let name = try IndependentCopy.copyName(for: longName, serial: 168)
        XCTAssertTrue(name.hasSuffix(" 副本 168.txt"))
        XCTAssertLessThanOrEqual(name.utf8.count, 255)
    }

    func testUnsupportedItemsAndInvalidDestinationsLeaveEverythingIntact() throws {
        let link = root.appendingPathComponent("别名")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: input)
        for unsupported in [link, try XCTUnwrap(destination), try XCTUnwrap(URL(string: "https://invalid.test/sample"))] {
            XCTAssertFalse(IndependentCopy.supports(unsupported))
            XCTAssertThrowsError(try IndependentCopy.create(from: unsupported, in: destination, progress: Progress()))
        }
        XCTAssertThrowsError(try IndependentCopy.create(from: input, in: input, progress: Progress()))
        let cancelled = Progress()
        cancelled.cancel()
        XCTAssertThrowsError(try IndependentCopy.create(from: input, in: destination, progress: cancelled))
        XCTAssertEqual(try contents(), [])
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    func testRemovingOrRelinkingDuringCopyCannotBringBackTheOldRecord() throws {
        let shelf = try Shelf(directory: root)
        let id = try XCTUnwrap(shelf.add([input]).first)
        let copy = try IndependentCopy.create(from: input, in: destination, progress: Progress())
        try shelf.remove([id])
        XCTAssertFalse(try shelf.adoptCopy(id, from: input, at: copy))
        XCTAssertTrue(try Shelf(directory: root).entries.isEmpty)
        try shelf.undoRemoval()
        let other = root.appendingPathComponent("新文件.txt")
        try Data("new".utf8).write(to: other)
        try shelf.relink(id, to: other)
        XCTAssertFalse(try shelf.adoptCopy(id, from: input, at: copy))
        XCTAssertEqual(try Shelf(directory: root).entries.first?.lastURL, other)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    func testSimultaneousSavesCreateTwoCompleteFiles() async throws {
        let original = try XCTUnwrap(input)
        let target = try XCTUnwrap(destination)
        async let first = IndependentCopy.create(from: original, in: target, progress: Progress())
        async let second = IndependentCopy.create(from: original, in: target, progress: Progress())
        let results = try await [first, second]
        XCTAssertEqual(Set(results).count, 2)
        XCTAssertEqual(try contents().count, 2)
        for url in results { XCTAssertEqual(try Data(contentsOf: url), bytes) }
    }

    func testRenameWhileCopyingDoesNotPublishAnAmbiguousResult() throws {
        let source = try XCTUnwrap(input)
        let other = root.appendingPathComponent("改名.txt")
        let large = Data(repeating: 0x2a, count: 4 * 1_024 * 1_024)
        try large.write(to: source)
        let progress = Progress(totalUnitCount: Int64(large.count))
        let token = progress.observe(\.completedUnitCount) { progress, _ in
            guard progress.completedUnitCount > 0, !progress.isFinished,
                  !FileManager.default.fileExists(atPath: other.path) else { return }
            try? FileManager.default.moveItem(at: source, to: other)
        }
        defer { token.invalidate() }
        XCTAssertThrowsError(try IndependentCopy.create(from: source, in: destination, progress: progress)) {
            guard case IndependentCopy.Failure.changed = $0 else { return XCTFail("Unexpected error \($0)") }
        }
        XCTAssertEqual(try contents(), [])
        XCTAssertEqual(try Data(contentsOf: other), large)
    }

    func testPreservesFileMetadataWithoutSharingPermissions() throws {
        let key = "io.github.Baylet.fixture"
        let data = Data("fixture-metadata".utf8)
        let size = data.count
        let result = data.withUnsafeBytes { setxattr(input.path, key, $0.baseAddress, size, 0, 0) }
        try XCTSkipIf(result != 0 && errno == ENOTSUP, "Fixture volume does not support extended attributes")
        XCTAssertEqual(result, 0)
        let copy = try IndependentCopy.create(from: input, in: destination, progress: Progress())
        var found = Data(count: size)
        XCTAssertEqual(found.withUnsafeMutableBytes { getxattr(copy.path, key, $0.baseAddress, size, 0, 0) }, size)
        XCTAssertEqual(found, data)
        let attributes = try FileManager.default.attributesOfItem(atPath: copy.path)
        let modes = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)
        XCTAssertEqual(modes.intValue & 0o077, 0)
    }
}
