import Foundation
import Vision
import CoreGraphics

struct Scope {
    var folders: [URL] = []
    var excluded = Set<String>()
    var pattern = ""
    var allImages = false

    mutating func add(_ urls: [URL]) {
        for url in urls.map(\.standardizedFileURL) where !folders.contains(where: { $0.path == url.path }) {
            folders.append(url)
        }
    }

    func load() -> (Review, [String: Library]) {
        var review = Review()
        var sources: [String: Library] = [:]
        for folder in folders where !excluded.contains(folder.path) {
            do {
                let source = try Library(folder)
                guard !sources.values.contains(where: { $0.sameFolder(as: source) }) else {
                    throw Problem("This folder is already included.")
                }
                let part = try source.scan(allImages: allImages, excluding: pattern)
                sources[source.folder.path] = source
                review.shots += part.shots
                review.issues += part.issues
            } catch {
                review.issues.append(Report(name: folder.path, message: error.localizedDescription))
            }
        }
        review.group()
        return (review, sources)
    }
}

// Immutable snapshot. No filter, row highlight or group operation adds to this batch.
struct Batch {
    let items: [Shot]
    let protected: [Shot]
    let sources: [String: Library]

    init?(_ review: Review, sources: [String: Library]) {
        guard review.canConfirm else { return nil }
        items = review.chosen
        protected = review.shots.filter { review.keepers.contains($0.id) }
        self.sources = sources
    }

    func execute(move: (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }) -> [Report] {
        items.map { shot in
            guard let library = sources[shot.parent] else {
                return Report(name: shot.id, message: "Source unavailable. Rescan.")
            }
            for group in shot.groups {
                let safe = protected.contains { keeper in
                    guard keeper.groups.contains(group), let source = sources[keeper.parent] else { return false }
                    do {
                        _ = try source.verified(keeper)
                        return true
                    } catch { return false }
                }
                if !safe {
                    return Report(name: shot.id, message: "\(group) keeper unavailable or changed. Rescan.")
                }
            }
            return library.trash([shot], move: move)[0]
        }
    }
}

enum Rescue {
    static func matches(in text: String) throws -> [String] {
        let types: NSTextCheckingResult.CheckingType = [.link, .date]
        let detector = try NSDataDetector(types: types.rawValue)
        var seen = Set<String>()
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            if match.resultType == .link {
                guard let scheme = match.url?.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
            }
            guard let range = Range(match.range, in: text) else { return nil }
            let raw = String(text[range])
            return seen.insert(raw).inserted ? raw : nil
        }
    }

    static func read(_ shot: Shot, from source: Library) throws -> [String] {
        let image = try source.preview(shot)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let lines = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        return try matches(in: lines.joined(separator: "\n"))
    }
}
