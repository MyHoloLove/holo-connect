import Foundation

/// A small rolling log of mirror-window input and the touches sent to the phone,
/// at ~/Library/Logs/holo.connect/mirror-input.log, for diagnosing control problems.
final class MirrorInputLog: @unchecked Sendable {
    static let shared = MirrorInputLog()

    private let queue = DispatchQueue(label: "holo.mirror.inputlog")
    private let start = Date()
    private var handle: FileHandle?
    let url: URL

    private init() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs/holo.connect", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        url = logs.appendingPathComponent("mirror-input.log")
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > 1_500_000 { try? FileManager.default.removeItem(at: url) }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        write("===== holo.connect mirror session log started \(Date()) =====")
    }

    func write(_ message: String) {
        let ms = Date().timeIntervalSince(start) * 1000
        let line = String(format: "%9.1f  ", ms) + message + "\n"
        queue.async { [handle] in handle?.write(Data(line.utf8)) }
    }
}
