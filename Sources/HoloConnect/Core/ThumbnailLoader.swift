import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Limits concurrent work. Waiters are resumed newest-first, so after a fast
/// scroll the thumbnails you're actually looking at load before older requests.
actor AsyncSemaphore {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) { available = count }

    func wait() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func signal() {
        if waiters.isEmpty {
            available += 1
        } else {
            waiters.removeLast().resume()
        }
    }
}

/// Generates and caches (memory + disk) thumbnails for images on the phone.
@MainActor
final class ThumbnailLoader {
    private let memory = NSCache<NSString, NSImage>()
    private let semaphore = AsyncSemaphore(4)
    private let directory: URL

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        directory = caches.appendingPathComponent("holo.connect/Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.countLimit = 600
    }

    func cached(deviceID: String, path: String, size: Int64) -> NSImage? {
        memory.object(forKey: Self.key(deviceID, path, size) as NSString)
    }

    func thumbnail(deviceID: String, serial: String, path: String, size: Int64) async -> NSImage? {
        let key = Self.key(deviceID, path, size)
        if let image = memory.object(forKey: key as NSString) { return image }

        let diskURL = directory.appendingPathComponent(key + ".jpg")
        if let image = await Self.loadFromDisk(diskURL) {
            memory.setObject(image, forKey: key as NSString)
            return image
        }

        guard let adb = ToolPaths.adb else { return nil }
        await semaphore.wait()
        if Task.isCancelled {
            await semaphore.signal()
            return nil
        }
        let image = await Self.generate(adb: adb, serial: serial, path: path, output: diskURL)
        await semaphore.signal()
        if let image { memory.setObject(image, forKey: key as NSString) }
        return image
    }

    func clearDiskCache() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.removeAllObjects()
    }

    private static func key(_ deviceID: String, _ path: String, _ size: Int64) -> String {
        let digest = SHA256.hash(data: Data("\(deviceID)|\(path)|\(size)".utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func loadFromDisk(_ url: URL) async -> NSImage? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }

    nonisolated private static func generate(adb: String, serial: String, path: String, output: URL) async -> NSImage? {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("holo-thumb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let result = try? await Shell.run(adb, ["-s", serial, "pull", path, temp.path], timeout: 90), result.ok,
              let source = CGImageSourceCreateWithURL(temp as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        if let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            CGImageDestinationFinalize(destination)
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
