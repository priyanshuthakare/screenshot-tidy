import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import ScreenshotTidy

final class LibraryTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private let first = "Screenshot 2025-02-03 at 09.00.00.png"
    private let second = "Screen Shot 2024-05-01 at 1.02.03 PM.PNG"

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        if let root { try fm.removeItem(at: root) }
    }

    @discardableResult private func fixture(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20,
            bitsPerComponent: 8, bytesPerRow: 20, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL,
            UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    func testDiscoveryAndOptIn() throws {
        let lib = try Library(root)
        XCTAssertTrue(try lib.scan(allImages: false).shots.isEmpty)
        let file = try fixture(first)
        try fm.copyItem(at: file, to: root.appendingPathComponent(second))
        try fixture("other.png")
        try fixture(".private.png")
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: false)
        try fixture("nested/" + first)
        try Data([1, 2]).write(to: root.appendingPathComponent("broken.jpeg"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.png"), withDestinationURL: file)
        let standard = try lib.scan(allImages: false)
        XCTAssertEqual(Set(standard.shots.map(\.name)), [first, second], "\(standard.issues)")
        XCTAssertTrue(standard.shots.allSatisfy { $0.exact == 1 && $0.similar == nil })
        let all = try lib.scan(allImages: true)
        XCTAssertEqual(Set(all.shots.map(\.name)), [first, second, "other.png"])
        XCTAssertTrue(all.issues.contains { $0.name == root.appendingPathComponent("broken.jpeg").path }, "\(all.issues)")
        XCTAssertFalse(Library.matches(root.appendingPathComponent("file.pdf"), allImages: true))
    }

    func testSelectionAndRescan() throws {
        try fixture(first)
        try fixture(second)
        let lib = try Library(root)
        var review = try lib.scan(allImages: false)
        XCTAssertTrue(review.chosen.isEmpty)
        review.selected.insert(root.appendingPathComponent(second).path)
        XCTAssertEqual(review.chosen.map(\.name), [second])
        review = try lib.scan(allImages: false)
        XCTAssertTrue(review.selected.isEmpty)
    }

    func testChangedMissingReplacedAndLinkAreRefused() throws {
        let lib = try Library(root)
        let file = try fixture(first)
        let backup = root.appendingPathComponent("backup.png")
        try fm.copyItem(at: file, to: backup)
        let original = try lib.scan(allImages: false).shots
        XCTAssertEqual(original.count, 1)
        func refused() {
            let reports = lib.trash(original) { _ in XCTFail("Unsafe move") }
            XCTAssertEqual(reports.map(\.moved), [false])
        }
        try Data([0]).write(to: file)
        refused()
        try fm.removeItem(at: file)
        refused()
        try fm.copyItem(at: backup, to: file)
        refused()
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: backup)
        refused()
    }

    func testOutsideFolderAndPartialFailure() throws {
        try fixture(first)
        try fixture(second)
        let sub = root.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: false)
        try fixture("sub/" + first)
        let outside = try Library(sub).scan(allImages: false).shots
        let lib = try Library(root)
        let batch = try lib.scan(allImages: false).shots
        var calls = [String]()
        let reports = lib.trash(outside + batch) { url in
            calls.append(url.lastPathComponent)
            if calls.count == 1 { throw CocoaError(.fileWriteNoPermission) }
        }
        XCTAssertEqual(calls, batch.map(\.name))
        XCTAssertEqual(reports.map(\.moved), [false, false, true])
        XCTAssertTrue(batch.allSatisfy { fm.fileExists(atPath: $0.url.path) })
    }

    func testBacklogScopeAndIndependentSameNameSelection() throws {
        let original = try fixture(first)
        let sub = root.appendingPathComponent("second", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: false)
        let copy = sub.appendingPathComponent(first)
        try fm.copyItem(at: original, to: copy)
        var scope = Scope()
        scope.add([root, sub, root])
        var (review, sources) = scope.load()
        XCTAssertEqual(sources.count, 2)
        XCTAssertEqual(Set(review.shots.map(\.id)), [original.path, copy.path])
        let chosen = try XCTUnwrap(review.shots.first { $0.url.path == copy.path })
        let keeper = try XCTUnwrap(review.shots.first { $0.url.path == original.path })
        XCTAssertEqual(chosen.exact, 1)
        XCTAssertNil(Batch(review, sources: sources))
        review.select(chosen, true)
        XCTAssertFalse(review.canConfirm)
        review.protect(keeper, true)
        review.select(keeper, true)
        XCTAssertEqual(review.chosen.map(\.id), [copy.path])
        let batch = try XCTUnwrap(Batch(review, sources: sources))
        review.selected.removeAll()
        var calls: [String] = []
        let reports = batch.execute { calls.append($0.path) }
        XCTAssertEqual(calls, [copy.path])
        XCTAssertEqual(reports.map(\.moved), [true])
        scope.excluded.insert(sub.path)
        let limited = scope.load().0
        XCTAssertEqual(limited.shots.map(\.id), [original.path])
        XCTAssertTrue(limited.keepers.isEmpty && limited.selected.isEmpty)
        scope.pattern = "SCREENSHOT"
        XCTAssertTrue(scope.load().0.shots.isEmpty)
    }

    func testKeeperDisappearsAfterStaging() throws {
        let original = try fixture(first)
        try fm.copyItem(at: original, to: root.appendingPathComponent(second))
        var scope = Scope()
        scope.add([root])
        let (scanned, sources) = scope.load()
        var review = scanned
        let keeper = try XCTUnwrap(review.shots.first { $0.name == first })
        let other = try XCTUnwrap(review.shots.first { $0.name == second })
        review.select(keeper, true)
        review.protect(keeper, true)
        XCTAssertTrue(review.chosen.isEmpty)
        review.select(other, true)
        let batch = try XCTUnwrap(Batch(review, sources: sources))
        try fm.removeItem(at: original)
        let results = batch.execute { _ in XCTFail("Keeper is missing") }
        XCTAssertEqual(results.map(\.moved), [false])
        XCTAssertTrue(fm.fileExists(atPath: other.id))
    }

    func testOverlappingGroupsRequireCoverageForBoth() throws {
        try fixture(first)
        try fixture(second)
        try fixture("third.png")
        var review = try Library(root).scan(allImages: true)
        guard review.shots.count == 3 else { return XCTFail("Expected three fixtures") }
        review.shots[0].exact = 1
        review.shots[1].exact = 1
        review.shots[2].exact = nil
        for i in review.shots.indices { review.shots[i].similar = 1 }
        let shots = review.shots
        review.select(shots[0], true)
        review.protect(shots[2], true)
        XCTAssertEqual(review.missingGroups, ["Exact 1"])
        review.protect(shots[1], true)
        XCTAssertTrue(review.canConfirm)
        review.protect(shots[1], false)
        XCTAssertFalse(review.canConfirm)
    }

    func testLocalDetectionPreservesTextAndDeduplicates() throws {
        let link = "https://example.org/notes"
        let matches = try Rescue.matches(in: "\(link)\n\(link)\n2031-09-23\nperson@example.org")
        XCTAssertEqual(matches.filter { $0 == link }.count, 1)
        XCTAssertTrue(matches.contains("2031-09-23"))
        XCTAssertFalse(matches.contains("person@example.org"))
        XCTAssertTrue(try Rescue.matches(in: "plain words").isEmpty)
    }
}
