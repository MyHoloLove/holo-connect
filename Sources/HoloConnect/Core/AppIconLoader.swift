import AppKit
import CryptoKit
import Foundation

struct AppIcon {
    let image: NSImage?
    /// Adaptive icons are square, edge-to-edge artwork the UI masks to a squircle.
    let fullBleed: Bool
    let label: String?

    init(image: NSImage?, fullBleed: Bool, label: String?) {
        self.image = image
        // Some older icons are plain squares: give those the same rounded shape.
        self.fullBleed = fullBleed || image.map(Self.hasSolidCorners) == true
        self.label = label
    }

    private static func hasSolidCorners(_ image: NSImage) -> Bool {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return [(0, 0), (side - 1, 0), (0, side - 1), (side - 1, side - 1)].allSatisfy { pixels[($0.1 * side + $0.0) * 4 + 3] > 240 }
    }
}

/// Loads each app's real icon (and name) out of its APK on the phone.
/// Results are cached on disk, keyed by the APK path — which changes when the app updates.
@MainActor
final class AppIconLoader {
    private var memory: [String: AppIcon] = [:]
    private var failed: Set<String> = []
    private let semaphore = AsyncSemaphore(3)
    private let directory: URL
    private static let renderSize = 192

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        directory = caches.appendingPathComponent("holo.connect/AppIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func cached(_ package: String) -> AppIcon? {
        memory[package]
    }

    func icon(package: String, serial: String, apks: [String]) async -> AppIcon? {
        if let hit = memory[package] { return hit }
        guard let base = apks.first, !failed.contains(package) else { return nil }

        let key = Self.key(package + "|" + base)
        let imageURL = directory.appendingPathComponent(key + ".png")
        let metaURL = directory.appendingPathComponent(key + ".json")
        if let disk = Self.loadFromDisk(image: imageURL, meta: metaURL) {
            memory[package] = disk
            return disk
        }

        guard let adb = ToolPaths.adb else { return nil }
        await semaphore.wait()
        if Task.isCancelled {
            await semaphore.signal()
            return nil
        }
        let extracted = await Self.extract(adb: adb, serial: serial, apks: apks)
        await semaphore.signal()

        guard let extracted else {
            failed.insert(package)
            return nil
        }
        let icon = AppIcon(image: extracted.image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) },
                           fullBleed: extracted.fullBleed, label: extracted.label)
        Self.saveToDisk(extracted, image: imageURL, meta: metaURL)
        memory[package] = icon
        return icon
    }

    func clearDiskCache() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.removeAll()
        failed.removeAll()
    }

    // MARK: Extraction

    private struct Extracted {
        let image: CGImage?
        let fullBleed: Bool
        let label: String?
    }

    nonisolated private static func extract(adb: String, serial: String, apks: [String]) async -> Extracted? {
        var apks = apks
        if apks.count == 1, let base = apks.first {
            apks += await ADB(path: adb).splitAPKs(serial, base: base) // sharp density bitmaps live in splits
        }
        let reader = APKReader(adb: adb, serial: serial, apks: apks)
        defer { reader.cleanUp() }

        guard let manifestData = await reader.file(0, "AndroidManifest.xml"),
              let manifest = BinaryXML.parse(manifestData),
              let application = manifest.child("application") else { return nil }

        // The base APK holds most resources; density splits hold the sharp bitmaps.
        var tables: [ResourceTable] = []
        for (index, apk) in apks.enumerated() where index == 0 || (apk as NSString).lastPathComponent.contains("dpi") {
            if let data = await reader.file(index, "resources.arsc"), let table = ResourceTable(data, source: index) {
                tables.append(table)
            }
        }
        let resources = ResourceSet(tables)
        let resolver = IconResolver(resources: resources) { value in
            guard let path = value.string else { return nil }
            return await reader.file(value.table.source, path)
        }

        let label = resolver.label(application.attribute("label"))
        var rendered: (image: CGImage, fullBleed: Bool)?
        for name in ["icon", "roundIcon"] {
            guard let attribute = application.attribute(name), attribute.value.isReference else { continue }
            rendered = await resolver.icon(attribute.value.data, size: renderSize)
            if rendered != nil { break }
        }
        guard rendered != nil || label != nil else { return nil }
        return Extracted(image: rendered?.image, fullBleed: rendered?.fullBleed ?? false, label: label)
    }

    // MARK: Disk cache

    nonisolated private static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func loadFromDisk(image: URL, meta: URL) -> AppIcon? {
        guard let data = try? Data(contentsOf: meta),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return AppIcon(image: NSImage(contentsOf: image),
                       fullBleed: info["fullBleed"] as? Bool ?? false,
                       label: info["label"] as? String)
    }

    nonisolated private static func saveToDisk(_ extracted: Extracted, image: URL, meta: URL) {
        if let cgImage = extracted.image,
           let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) {
            try? png.write(to: image)
        }
        var info: [String: Any] = ["fullBleed": extracted.fullBleed]
        if let label = extracted.label { info["label"] = label }
        if let data = try? JSONSerialization.data(withJSONObject: info) { try? data.write(to: meta) }
    }
}

/// Reads individual files out of an app's APKs. Uses the phone's own `unzip`
/// so only the needed bytes cross the cable; falls back to copying the APK.
final class APKReader: @unchecked Sendable {
    private let adb: String
    private let serial: String
    private let apks: [String]
    private let lock = NSLock()
    private var remoteWorks: Bool?
    private var localCopies: [Int: URL] = [:]
    private let tempFolder = FileManager.default.temporaryDirectory.appendingPathComponent("holo-apk-\(UUID().uuidString)")

    init(adb: String, serial: String, apks: [String]) {
        self.adb = adb
        self.serial = serial
        self.apks = apks
    }

    func file(_ index: Int, _ entry: String) async -> Data? {
        guard index >= 0, index < apks.count, !entry.isEmpty else { return nil }

        if remoteState != false {
            let command = "unzip -p \(ADB.quote(apks[index])) \(ADB.quote(entry))"
            if let result = try? await Shell.run(adb, ["-s", serial, "shell", command], timeout: 60),
               result.ok, !result.stdout.isEmpty, !Self.looksLikeError(result.stdout) {
                remoteState = true
                return result.stdout
            }
            // If unzip worked before, the entry just isn't there.
            if remoteState == true { return nil }
            remoteState = false
        }

        guard let local = await localCopy(index),
              let result = try? await Shell.run("/usr/bin/unzip", ["-p", local.path, entry], timeout: 60),
              result.ok, !result.stdout.isEmpty else { return nil }
        return result.stdout
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: tempFolder)
    }

    private var remoteState: Bool? {
        get { lock.withLock { remoteWorks } }
        set { lock.withLock { remoteWorks = newValue } }
    }

    private func localCopy(_ index: Int) async -> URL? {
        if let existing = lock.withLock({ localCopies[index] }) { return existing }
        try? FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
        let destination = tempFolder.appendingPathComponent("\(index).apk")
        guard let result = try? await Shell.run(adb, ["-s", serial, "pull", apks[index], destination.path], timeout: 300),
              result.ok else { return nil }
        lock.withLock { localCopies[index] = destination }
        return destination
    }

    private static func looksLikeError(_ data: Data) -> Bool {
        guard data.count < 600 else { return false }
        let text = String(decoding: data, as: UTF8.self).lowercased()
        return ["not found", "no such", "unzip:", "permission denied", "inaccessible"].contains { text.contains($0) }
    }
}
