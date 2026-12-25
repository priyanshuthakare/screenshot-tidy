import Foundation
import CoreGraphics
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import Darwin

struct Stamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let bytes: Int64
    let modified: Date
    let changeSeconds: Int
    let changeNanos: Int

    init(_ s: stat) {
        device = s.st_dev
        inode = s.st_ino
        bytes = s.st_size
        modified = Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec)
                        + Double(s.st_mtimespec.tv_nsec) / 1e9)
        changeSeconds = s.st_ctimespec.tv_sec
        changeNanos = s.st_ctimespec.tv_nsec
    }

    func sameObject(_ other: Stamp) -> Bool {
        device == other.device && inode == other.inode
    }
}

struct Shot: Identifiable {
    let url: URL
    let stamp: Stamp
    let digest: String
    let hash: UInt64
    let thumbnail: CGImage
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var parent: String { url.deletingLastPathComponent().path }
    var groups: [String] {
        [exact.map { "Exact \($0)" }, similar.map { "Similar \($0)" }].compactMap { $0 }
    }
    var exact: Int?
    var similar: Int?
}

struct Report: Identifiable {
    let id = UUID()
    let name: String
    let message: String
    var moved = false
}

struct Review {
    var shots: [Shot] = []
    var issues: [Report] = []
    var selected = Set<String>()
    var keepers = Set<String>()

    mutating func protect(_ shot: Shot, _ value: Bool) {
        if value {
            selected.remove(shot.id)
            keepers.insert(shot.id)
        } else {
            keepers.remove(shot.id)
        }
    }

    mutating func select(_ shot: Shot, _ value: Bool) {
        if value && !keepers.contains(shot.id) { selected.insert(shot.id) }
        else { selected.remove(shot.id) }
    }

    var missingGroups: [String] {
        let protected = shots.filter { keepers.contains($0.id) }.flatMap(\.groups)
        return Set(chosen.flatMap(\.groups)).subtracting(protected).sorted()
    }

    var canConfirm: Bool {
        !selected.isEmpty && chosen.count == selected.count &&
        keepers.isDisjoint(with: selected) && missingGroups.isEmpty
    }

    var chosen: [Shot] { shots.filter { selected.contains($0.id) } }

    mutating func group() {
        let result = Grouping.groups(shots.map {
            Fingerprint(name: $0.id, digest: $0.digest, hash: $0.hash)
        })
        for i in shots.indices {
            let key = shots[i].id
            shots[i].exact = result.exact[key]
            shots[i].similar = result.similar[key]
        }
    }
}

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

struct Library {
    let folder: URL
    private let identity: Stamp
    func sameFolder(as other: Library) -> Bool { identity.sameObject(other.identity) }
    private static let changed = Problem("Missing, replaced or changed. Rescan before trying again.")

    init(_ url: URL) throws {
        // Keep the picker's spelling (e.g. /var vs /private/var) throughout the review.
        folder = url
        identity = try Self.inspect(folder, directory: true)
    }

    private static func inspect(_ url: URL, directory: Bool = false) throws -> Stamp {
        var s = stat()
        guard lstat(url.path, &s) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard (s.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG) else {
            throw Problem("Skipped a link or unexpected file type.")
        }
        return Stamp(s)
    }

    static func matches(_ url: URL, allImages: Bool) -> Bool {
        guard ["png", "jpg", "jpeg", "heic"].contains(url.pathExtension.lowercased()) else { return false }
        return allImages || url.lastPathComponent.range(
            of: #"^(Screenshot|Screen Shot) \d{4}-\d{2}-\d{2} at .+\.[^.]+$"#,
            options: .regularExpression) != nil
    }

    private func checkFolder() throws {
        guard identity.sameObject(try Self.inspect(folder, directory: true)) else { throw Self.changed }
    }

    private func read(_ url: URL) throws -> (Data, Stamp, String) {
        // Compare the exact direct-child path without resolving a potentially replaced link.
        let name = url.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              folder.appendingPathComponent(name, isDirectory: false).path.utf8.elementsEqual(url.path.utf8)
        else { throw Problem("File path is outside the selected folder.") }
        try checkFolder()
        let before = try Self.inspect(url)
        guard before.bytes <= 128 * 1024 * 1024 else { throw Problem("Over the 128 MiB review limit.") }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, Stamp(s) == before else { throw Self.changed }
        let data = try file.read(upToCount: Int(before.bytes) + 1) ?? Data()
        guard data.count == Int(before.bytes), try Self.inspect(url) == before else { throw Self.changed }
        return (data, before, Data(SHA256.hash(data: data)).base64EncodedString())
    }

    private static func image(_ data: Data, limit: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.heic.identifier].contains(type as String),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw Problem("Damaged or unsupported image.")
        }
        return image
    }

    private static func differenceHash(_ image: CGImage) throws -> UInt64 {
        guard let context = CGContext(data: nil, width: 9, height: 8, bitsPerComponent: 8,
                                      bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw Problem("Could not compare image.")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 9, height: 8))
        var bits: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                let i = y * 9 + x
                bits = (bits << 1) | (pixels[i] > pixels[i + 1] ? 1 : 0)
            }
        }
        return bits
    }

    func scan(allImages: Bool, excluding: String = "") throws -> Review {
        try checkFolder()
        let entries = try FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        // Enumeration may canonicalize the parent. Use only the returned child name
        // under the original, identity-checked directory, without resolving links.
        let urls = entries.map { folder.appendingPathComponent($0.lastPathComponent, isDirectory: false) }
        var result = Review()
        // Swift String equality folds canonically equivalent Unicode spellings.
        // Never let a single checkbox refer to two directory entries.
        let names = Dictionary(grouping: urls, by: { $0.lastPathComponent })
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where Self.matches(url, allImages: allImages) &&
                (excluding.isEmpty || !url.lastPathComponent.localizedCaseInsensitiveContains(excluding)) {
            try Task.checkCancellation()
            do {
                guard names[url.lastPathComponent]?.count == 1 else {
                    throw Problem("Ambiguous Unicode filename. Rename before reviewing.")
                }
                let shot = try autoreleasepool { () throws -> Shot in
                    let (data, stamp, digest) = try read(url)
                    let image = try Self.image(data, limit: 240)
                    return Shot(url: url, stamp: stamp, digest: digest,
                                hash: try Self.differenceHash(image), thumbnail: image)
                }
                result.shots.append(shot)
            } catch {
                result.issues.append(Report(name: url.path, message: error.localizedDescription))
            }
        }
        try checkFolder()
        result.group()
        return result
    }

    func verified(_ shot: Shot) throws -> Data {
        let (data, stamp, digest) = try read(shot.url)
        guard stamp == shot.stamp, digest == shot.digest else { throw Self.changed }
        return data
    }

    func preview(_ shot: Shot) throws -> CGImage {
        try Self.image(verified(shot), limit: 1800)
    }

    func trash(_ confirmed: [Shot], move: (URL) throws -> Void) -> [Report] {
        confirmed.map { shot in
            do {
                _ = try verified(shot)
                try checkFolder()
                guard try Self.inspect(shot.url) == shot.stamp else { throw Self.changed }
                try move(shot.url)
                return Report(name: shot.id, message: "Moved to Trash", moved: true)
            } catch {
                return Report(name: shot.id, message: error.localizedDescription)
            }
        }
    }
}
