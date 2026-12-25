import XCTest
@testable import ScreenshotTidy

final class GroupingTests: XCTestCase {
    func testEmptyInputYieldsEmptyMaps() {
        let result = Grouping.groups([])
        XCTAssertTrue(result.exact.isEmpty)
        XCTAssertTrue(result.similar.isEmpty)
    }

    func testUniqueFilesAreUngrouped() {
        let items = [
            fingerprint("a.png", digest: "d1", hash: 0),
            fingerprint("b.png", digest: "d2", hash: bits(8)),
            fingerprint("c.png", digest: "d3", hash: bits(16))
        ]

        let result = Grouping.groups(items)
        XCTAssertTrue(result.exact.isEmpty)
        XCTAssertTrue(result.similar.isEmpty)
    }

    func testIdenticalDigestsFormExactGroupWithOneBasedID() {
        let items = [
            fingerprint("b.png", digest: "same", hash: 42),
            fingerprint("a.png", digest: "same", hash: 42)
        ]

        let result = Grouping.groups(items)
        XCTAssertEqual(result.exact["a.png"], 1)
        XCTAssertEqual(result.exact["b.png"], 1)
        XCTAssertTrue(result.similar.isEmpty)
    }

    func testExactDuplicatesAreNotLabeledSimilar() {
        let items = [
            fingerprint("shot-1.png", digest: "dup", hash: 7),
            fingerprint("shot-2.png", digest: "dup", hash: 7),
            fingerprint("shot-3.png", digest: "dup", hash: 7)
        ]

        let result = Grouping.groups(items)
        XCTAssertEqual(Set(result.exact.values), [1])
        XCTAssertEqual(result.exact.count, 3)
        XCTAssertTrue(result.similar.isEmpty)
    }

    func testTwoExactClustersReceiveIncreasingIDsBySortedName() {
        let items = [
            fingerprint("zeta-2.png", digest: "z", hash: bits(20)),
            fingerprint("alpha-2.png", digest: "a", hash: 0),
            fingerprint("zeta-1.png", digest: "z", hash: bits(20)),
            fingerprint("alpha-1.png", digest: "a", hash: 0)
        ]

        let result = Grouping.groups(items)
        XCTAssertEqual(result.exact["alpha-1.png"], 1)
        XCTAssertEqual(result.exact["alpha-2.png"], 1)
        XCTAssertEqual(result.exact["zeta-1.png"], 2)
        XCTAssertEqual(result.exact["zeta-2.png"], 2)
        XCTAssertTrue(result.similar.isEmpty)
    }

    func testHammingDistanceAtThresholdIsSimilar() {
        let items = [
            fingerprint("left.png", digest: "d-left", hash: 0),
            fingerprint("right.png", digest: "d-right", hash: bits(5))
        ]

        XCTAssertEqual(Grouping.hammingDistance(0, bits(5)), 5)

        let result = Grouping.groups(items)
        XCTAssertTrue(result.exact.isEmpty)
        XCTAssertEqual(result.similar["left.png"], 1)
        XCTAssertEqual(result.similar["right.png"], 1)
    }

    func testHammingDistanceAboveThresholdIsNotSimilar() {
        let items = [
            fingerprint("left.png", digest: "d-left", hash: 0),
            fingerprint("right.png", digest: "d-right", hash: bits(6))
        ]

        XCTAssertEqual(Grouping.hammingDistance(0, bits(6)), 6)

        let result = Grouping.groups(items)
        XCTAssertTrue(result.exact.isEmpty)
        XCTAssertTrue(result.similar.isEmpty)
    }

    func testSameHashDifferentDigestIsSimilarNotExact() {
        let items = [
            fingerprint("export.png", digest: "png-bytes", hash: 99),
            fingerprint("export.jpg", digest: "jpeg-bytes", hash: 99)
        ]

        let result = Grouping.groups(items)
        XCTAssertTrue(result.exact.isEmpty)
        XCTAssertEqual(result.similar["export.png"], 1)
        XCTAssertEqual(result.similar["export.jpg"], 1)
    }

    func testExactClusterJoinsSimilarGroupWhenADistinctDigestIsNearby() {
        let items = [
            fingerprint("copy-a.png", digest: "same", hash: 0),
            fingerprint("copy-b.png", digest: "same", hash: 0),
            fingerprint("edited.png", digest: "edited", hash: bits(3))
        ]

        let result = Grouping.groups(items)
        XCTAssertEqual(result.exact["copy-a.png"], 1)
        XCTAssertEqual(result.exact["copy-b.png"], 1)
        XCTAssertNil(result.exact["edited.png"])

        XCTAssertEqual(result.similar["copy-a.png"], 1)
        XCTAssertEqual(result.similar["copy-b.png"], 1)
        XCTAssertEqual(result.similar["edited.png"], 1)
    }

    func testGreedyRepresentativeDoesNotChainThroughANeighbor() {
        // a—b distance 5, b—c distance 5, a—c distance 10.
        // After sorting, a is the representative, so c starts a new cluster.
        let hashA: UInt64 = 0
        let hashB: UInt64 = bits(5)
        let hashC: UInt64 = bits(10)

        XCTAssertEqual(Grouping.hammingDistance(hashA, hashB), 5)
        XCTAssertEqual(Grouping.hammingDistance(hashB, hashC), 5)
        XCTAssertEqual(Grouping.hammingDistance(hashA, hashC), 10)

        let items = [
            fingerprint("c.png", digest: "dc", hash: hashC),
            fingerprint("a.png", digest: "da", hash: hashA),
            fingerprint("b.png", digest: "db", hash: hashB)
        ]

        let result = Grouping.groups(items)
        XCTAssertTrue(result.exact.isEmpty)
        XCTAssertEqual(result.similar["a.png"], 1)
        XCTAssertEqual(result.similar["b.png"], 1)
        XCTAssertNil(result.similar["c.png"])
    }

    func testFileNearTwoRepresentativesJoinsTheEarlierOne() {
        // Sorted order: a then b then c.
        // a hash 0; b is distance 6 so it becomes a second representative;
        // c is distance 5 from both and must join a.
        let hashA: UInt64 = 0
        let hashB: UInt64 = 0b1110_0111
        let hashC: UInt64 = 0b0001_1111

        XCTAssertEqual(Grouping.hammingDistance(hashA, hashB), 6)
        XCTAssertEqual(Grouping.hammingDistance(hashA, hashC), 5)
        XCTAssertEqual(Grouping.hammingDistance(hashB, hashC), 5)

        let items = [
            fingerprint("c.png", digest: "dc", hash: hashC),
            fingerprint("b.png", digest: "db", hash: hashB),
            fingerprint("a.png", digest: "da", hash: hashA)
        ]

        let result = Grouping.groups(items)
        XCTAssertEqual(result.similar["a.png"], 1)
        XCTAssertEqual(result.similar["c.png"], 1)
        XCTAssertNil(result.similar["b.png"])
    }

    func testTwoSimilarClustersGetSeparateOneBasedIDs() {
        let items = [
            fingerprint("m1.png", digest: "m1", hash: bits(20)),
            fingerprint("a1.png", digest: "a1", hash: 0),
            fingerprint("m2.png", digest: "m2", hash: bits(20) ^ bits(2)),
            fingerprint("a2.png", digest: "a2", hash: bits(4))
        ]

        let result = Grouping.groups(items)
        XCTAssertEqual(result.similar["a1.png"], 1)
        XCTAssertEqual(result.similar["a2.png"], 1)
        XCTAssertEqual(result.similar["m1.png"], 2)
        XCTAssertEqual(result.similar["m2.png"], 2)
        XCTAssertFalse(result.similar.values.contains(0))
    }

    func testShuffledInputIsDeterministic() {
        let canonical = [
            fingerprint("a.png", digest: "dup", hash: 0),
            fingerprint("b.png", digest: "dup", hash: 0),
            fingerprint("c.png", digest: "near", hash: bits(2)),
            fingerprint("d.png", digest: "far", hash: bits(12)),
            fingerprint("e.png", digest: "other", hash: bits(12) ^ 1)
        ]
        let shuffled = [
            canonical[4], canonical[1], canonical[3], canonical[0], canonical[2]
        ]

        let first = Grouping.groups(canonical)
        let second = Grouping.groups(shuffled)

        XCTAssertEqual(first.exact, second.exact)
        XCTAssertEqual(first.similar, second.similar)
        XCTAssertEqual(first.exact["a.png"], 1)
        XCTAssertEqual(first.exact["b.png"], 1)
        XCTAssertEqual(first.similar["a.png"], 1)
        XCTAssertEqual(first.similar["b.png"], 1)
        XCTAssertEqual(first.similar["c.png"], 1)
        XCTAssertEqual(first.similar["d.png"], 2)
        XCTAssertEqual(first.similar["e.png"], 2)
    }

    func testSingletonExactDigestDoesNotCreateAGroup() {
        let items = [
            fingerprint("only.png", digest: "unique", hash: 123)
        ]

        let result = Grouping.groups(items)
        XCTAssertTrue(result.exact.isEmpty)
        XCTAssertTrue(result.similar.isEmpty)
    }

    private func fingerprint(_ name: String, digest: String, hash: UInt64) -> Fingerprint {
        Fingerprint(name: name, digest: digest, hash: hash)
    }

    /// Lowest `count` bits set, used to build known Hamming distances from 0.
    private func bits(_ count: Int) -> UInt64 {
        precondition(count >= 0 && count <= 64)
        if count == 0 { return 0 }
        if count == 64 { return UInt64.max }
        return (UInt64(1) << count) - 1
    }
}
