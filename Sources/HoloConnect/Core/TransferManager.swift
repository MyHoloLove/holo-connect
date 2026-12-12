import Foundation
import Observation

@MainActor @Observable
final class Transfer: Identifiable {
    enum Direction { case download, upload, install }
    enum State: Equatable { case queued, running, finished, failed(String), cancelled }

    let id = UUID()
    let title: String
    let direction: Direction
    let serial: String
    fileprivate let arguments: [String]
    var progress: Double?
    var state: State = .queued
    /// The file on the Mac (for downloads).
    var destination: URL?
    /// The folder on the phone (for uploads).
    var remoteFolder: String?
    var onComplete: ((Transfer) -> Void)?
    fileprivate var process: StreamingProcess?

    init(title: String, direction: Direction, serial: String, arguments: [String]) {
        self.title = title
        self.direction = direction
        self.serial = serial
        self.arguments = arguments
    }

    var isActive: Bool { state == .queued || state == .running }

    var statusText: String {
        switch state {
        case .queued: return "Waiting…"
        case .running:
            if let progress { return "\(Int(progress * 100))%" }
            return direction == .install ? "Installing…" : "Copying…"
        case .finished:
            switch direction {
            case .download: return "Saved to \(destination?.deletingLastPathComponent().lastPathComponent ?? "Mac")"
            case .upload: return "Copied to phone"
            case .install: return "Installed"
            }
        case .failed(let message): return message
        case .cancelled: return "Cancelled"
        }
    }
}

/// Queues adb push/pull/install operations and reports live progress.
@MainActor @Observable
final class TransferManager {
    private(set) var transfers: [Transfer] = []
    private var queue: [Transfer] = []
    private var running: Transfer?
    var adbPath: String?

    var active: [Transfer] { transfers.filter(\.isActive) }
    var hasActive: Bool { transfers.contains(where: \.isActive) }

    var overallProgress: Double? {
        let items = active
        guard !items.isEmpty else { return nil }
        let total = items.reduce(0.0) { $0 + ($1.progress ?? 0) }
        return total / Double(items.count)
    }

    // MARK: Public API

    @discardableResult
    func download(_ file: RemoteFile, serial: String, to folder: URL, uniqueName: Bool = true, onComplete: ((Transfer) -> Void)? = nil) -> Transfer {
        let destination = uniqueName ? Self.uniqueURL(in: folder, name: file.name) : folder.appendingPathComponent(file.name)
        let transfer = Transfer(title: file.name, direction: .download, serial: serial,
                                arguments: ["-s", serial, "pull", "-a", file.path, destination.path])
        transfer.destination = destination
        transfer.onComplete = onComplete
        enqueue(transfer)
        return transfer
    }

    @discardableResult
    func upload(_ url: URL, serial: String, to remoteFolder: String, onComplete: ((Transfer) -> Void)? = nil) -> Transfer {
        let folder = remoteFolder.hasSuffix("/") ? remoteFolder : remoteFolder + "/"
        let transfer = Transfer(title: url.lastPathComponent, direction: .upload, serial: serial,
                                arguments: ["-s", serial, "push", url.path, folder])
        transfer.remoteFolder = folder
        transfer.onComplete = onComplete
        enqueue(transfer)
        return transfer
    }

    @discardableResult
    func install(_ apk: URL, serial: String, onComplete: ((Transfer) -> Void)? = nil) -> Transfer {
        let transfer = Transfer(title: apk.lastPathComponent, direction: .install, serial: serial,
                                arguments: ["-s", serial, "install", "-r", apk.path])
        transfer.onComplete = onComplete
        enqueue(transfer)
        return transfer
    }

    func cancel(_ transfer: Transfer) {
        guard transfer.isActive else { return }
        transfer.state = .cancelled
        transfer.process?.terminate()
        queue.removeAll { $0.id == transfer.id }
    }

    func clearFinished() {
        transfers.removeAll { !$0.isActive }
    }

    // MARK: Queue

    private func enqueue(_ transfer: Transfer) {
        transfers.insert(transfer, at: 0)
        queue.append(transfer)
        pump()
    }

    private func pump() {
        guard running == nil, let adbPath else { return }
        guard !queue.isEmpty else { return }
        let transfer = queue.removeFirst()
        guard transfer.state == .queued else { pump(); return }

        running = transfer
        transfer.state = .running

        // Running adb inside a pseudo-terminal makes it print live "[ 42%]" progress.
        var env = Shell.environment
        env["TERM"] = "xterm-256color"
        let process = StreamingProcess(executable: "/usr/bin/script",
                                       arguments: ["-q", "/dev/null", adbPath] + transfer.arguments,
                                       environment: env)
        transfer.process = process

        do {
            try process.start(onOutput: { chunk in
                guard let percent = Self.lastPercent(in: chunk) else { return }
                Task { @MainActor in
                    if transfer.state == .running { transfer.progress = min(1, Double(percent) / 100) }
                }
            }, onExit: { status, output in
                Task { @MainActor in self.finish(transfer, status: status, output: output) }
            })
        } catch {
            finish(transfer, status: -1, output: error.localizedDescription)
        }
    }

    private func finish(_ transfer: Transfer, status: Int32, output: String) {
        transfer.process = nil
        if transfer.state == .running {
            let failedInstall = transfer.direction == .install && !output.contains("Success")
            if status == 0 && !failedInstall {
                transfer.progress = 1
                transfer.state = .finished
                if transfer.direction == .download, let url = transfer.destination {
                    // Bounces the Downloads stack in the Dock, like Safari does.
                    DistributedNotificationCenter.default().post(name: Notification.Name("com.apple.DownloadFileFinished"), object: url.path)
                }
            } else {
                transfer.state = .failed(Self.errorMessage(from: output))
            }
        } else if transfer.state == .cancelled, let url = transfer.destination {
            try? FileManager.default.removeItem(at: url)
        }
        transfer.onComplete?(transfer)
        running = nil
        pump()
    }

    // MARK: Helpers

    nonisolated private static let percentRegex = try! NSRegularExpression(pattern: #"\[\s*(\d{1,3})%\]"#)

    nonisolated static func lastPercent(in text: String) -> Int? {
        let ns = text as NSString
        guard let match = percentRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).last else { return nil }
        return Int(ns.substring(with: match.range(at: 1)))
    }

    private static func errorMessage(from output: String) -> String {
        let lines = output
            .replacingOccurrences(of: "\r", with: "\n")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[") && !$0.hasPrefix("^D") }
        if let failure = lines.last(where: { $0.contains("Failure") }) {
            let code = failure.firstMatch(#"\[(\w+)"#)?.first ?? failure
            return "Install failed: " + code.replacingOccurrences(of: "INSTALL_FAILED_", with: "").replacingOccurrences(of: "_", with: " ").capitalized
        }
        let line = lines.last(where: { $0.contains("error") }) ?? lines.last ?? "Transfer failed."
        return ShellError.failed(line).localizedDescription
    }

    static func uniqueURL(in folder: URL, name: String) -> URL {
        let fm = FileManager.default
        var candidate = folder.appendingPathComponent(name)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        repeat {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        } while fm.fileExists(atPath: candidate.path)
        return candidate
    }
}
