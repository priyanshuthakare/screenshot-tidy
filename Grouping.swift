import Foundation

/// Content digest plus a 64-bit difference hash for one screenshot.
struct Fingerprint {
    let name: String
    let digest: String
    let hash: UInt64
}

/// Deterministic exact-digest and similar-dHash grouping.
///
/// Exact groups collect files that share a content `digest`.
/// Similar groups use greedy representative clustering on dHash Hamming
/// distance, after a stable sort by name. A similar group is kept only when
/// it contains at least two distinct digests, so identical files stay labeled
/// as exact duplicates rather than as mere lookalikes.
enum Grouping {
    /// Inclusive Hamming-distance cutoff for dHash similarity.
    static let similarHammingThreshold = 5

    /// Maps each grouped file name to a 1-based group ID.
    /// Ungrouped files are omitted from both dictionaries.
    static func groups(_ items: [Fingerprint]) -> (exact: [String: Int], similar: [String: Int]) {
        let sorted = items.sorted(by: isOrderedBefore)
        return (exactGroups(sorted), similarGroups(sorted))
    }

    static func hammingDistance(_ lhs: UInt64, _ rhs: UInt64) -> Int {
        (lhs ^ rhs).nonzeroBitCount
    }

    private static func isOrderedBefore(_ lhs: Fingerprint, _ rhs: Fingerprint) -> Bool {
        if lhs.name != rhs.name { return lhs.name < rhs.name }
        if lhs.digest != rhs.digest { return lhs.digest < rhs.digest }
        return lhs.hash < rhs.hash
    }

    /// Exact duplicates: same digest, two or more files. IDs follow the
    /// sorted order of each digest's first file name.
    private static func exactGroups(_ sorted: [Fingerprint]) -> [String: Int] {
        var membersByDigest: [String: [Fingerprint]] = [:]
        for item in sorted {
            membersByDigest[item.digest, default: []].append(item)
        }

        var exact: [String: Int] = [:]
        var nextID = 1
        var seenDigests = Set<String>()

        for item in sorted {
            if seenDigests.contains(item.digest) { continue }
            seenDigests.insert(item.digest)

            guard let members = membersByDigest[item.digest], members.count >= 2 else {
                continue
            }

            for member in members {
                exact[member.name] = nextID
            }
            nextID += 1
        }

        return exact
    }

    /// Similar candidates: greedy representative dHash clustering.
    /// Each file joins the earliest representative within the Hamming cutoff;
    /// otherwise it becomes a new representative. Groups need two or more
    /// files and two or more distinct digests.
    private static func similarGroups(_ sorted: [Fingerprint]) -> [String: Int] {
        var clusters: [(representative: Fingerprint, members: [Fingerprint])] = []

        for item in sorted {
            if let index = clusters.firstIndex(where: {
                hammingDistance($0.representative.hash, item.hash) <= similarHammingThreshold
            }) {
                clusters[index].members.append(item)
            } else {
                clusters.append((representative: item, members: [item]))
            }
        }

        var similar: [String: Int] = [:]
        var nextID = 1

        for cluster in clusters {
            let distinctDigests = Set(cluster.members.map(\.digest))
            guard cluster.members.count >= 2, distinctDigests.count >= 2 else {
                continue
            }

            for member in cluster.members {
                similar[member.name] = nextID
            }
            nextID += 1
        }

        return similar
    }
}
