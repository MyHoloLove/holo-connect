import Foundation

/// Result of a finished command-line process.
struct ShellResult: Sendable {
    let status: Int32
    let stdout: Data
    let stderr: Data

    var ok: Bool { status == 0 }
    var out: String { String(decoding: stdout, as: UTF8.self) }
    var err: String { String(decoding: stderr, as: UTF8.self) }

    /// The most useful human-readable message from the process.
    var message: String {
        let e = err.trimmingCharacters(in: .whitespacesAndNewlines)
        return e.isEmpty ? out.trimmingCharacters(in: .whitespacesAndNewlines) : e
    }
}

enum ShellError: LocalizedError {
    case notFound(String)
    case timedOut(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let tool): return "\(tool) couldn’t be found on this Mac."
        case .timedOut(let command): return "“\(command)” took too long to respond."
        case .failed(let message): return Self.clean(message)
        }
    }

    private static func clean(_ message: String) -> String {
        var m = message.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["adb: error: ", "error: ", "adb: "] where m.hasPrefix(prefix) {
            m.removeFirst(prefix.count)
        }
        return m.isEmpty ? "Something went wrong." : m.prefix(1).uppercased() + m.dropFirst()
    }
}

/// A tiny lock-protected box for sharing mutable state with process callbacks.
final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Paths to the external tools, readable from any thread.
enum ToolPaths {
    private static let adbBox = Box<String?>(nil)
    private static let scrcpyBox = Box<String?>(nil)
    static var adb: String? { get { adbBox.value } set { adbBox.value = newValue } }
    static var scrcpy: String? { get { scrcpyBox.value } set { scrcpyBox.value = newValue } }
}

enum Shell {
    /// GUI apps don't inherit the user's shell PATH, so look in the usual places.
    static let searchPaths: [String] = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        NSHomeDirectory() + "/Library/Android/sdk/platform-tools",
        "/opt/local/bin",
        "/usr/bin",
        "/bin",
    ]

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = (searchPaths + [existing]).joined(separator: ":")
        env["ADB_MDNS_OPENSCREEN"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        if let adb = ToolPaths.adb { env["ADB"] = adb }
        return env
    }

    /// Runs a process to completion. Output is captured through temporary files rather than
    /// pipes so a long-lived grandchild (like the adb server) can never block us.
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval? = 45) async throws -> ShellResult {
        try await withCheckedThrowingContinuation { continuation in
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory
            let outURL = tmp.appendingPathComponent("relay-\(UUID().uuidString).out")
            let errURL = tmp.appendingPathComponent("relay-\(UUID().uuidString).err")
            fm.createFile(atPath: outURL.path, contents: nil)
            fm.createFile(atPath: errURL.path, contents: nil)

            @Sendable func cleanup() {
                try? FileManager.default.removeItem(at: outURL)
                try? FileManager.default.removeItem(at: errURL)
            }

            guard let outHandle = try? FileHandle(forWritingTo: outURL),
                  let errHandle = try? FileHandle(forWritingTo: errURL) else {
                cleanup()
                continuation.resume(throwing: ShellError.failed("Couldn’t create temporary files."))
                return
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment
            process.standardOutput = outHandle
            process.standardError = errHandle
            process.standardInput = FileHandle.nullDevice

            let timedOut = Box(false)
            let timer = Box<DispatchWorkItem?>(nil)

            process.terminationHandler = { proc in
                timer.value?.cancel()
                try? outHandle.close()
                try? errHandle.close()
                let out = (try? Data(contentsOf: outURL)) ?? Data()
                let err = (try? Data(contentsOf: errURL)) ?? Data()
                cleanup()
                if timedOut.value {
                    let name = ([URL(fileURLWithPath: executable).lastPathComponent] + arguments.prefix(3)).joined(separator: " ")
                    continuation.resume(throwing: ShellError.timedOut(name))
                } else {
                    continuation.resume(returning: ShellResult(status: proc.terminationStatus, stdout: out, stderr: err))
                }
            }

            do {
                try process.run()
            } catch {
                try? outHandle.close()
                try? errHandle.close()
                cleanup()
                continuation.resume(throwing: ShellError.notFound(URL(fileURLWithPath: executable).lastPathComponent))
                return
            }

            if let timeout {
                let item = DispatchWorkItem { [weak process] in
                    guard let process, process.isRunning else { return }
                    timedOut.value = true
                    process.terminate()
                }
                timer.value = item
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: item)
            }
        }
    }
}

/// A long-running process whose output is streamed as it arrives (transfers, scrcpy, brew).
final class StreamingProcess: @unchecked Sendable {
    private let process = Process()
    private let pipe = Pipe()
    private let tail = Box("")
    let startedAt = Date()

    init(executable: String, arguments: [String], environment: [String: String] = Shell.environment) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
    }

    var isRunning: Bool { process.isRunning }
    var output: String { tail.value }

    func start(onOutput: @escaping @Sendable (String) -> Void = { _ in },
               onExit: @escaping @Sendable (_ status: Int32, _ output: String) -> Void) throws {
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let tail = self.tail
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let chunk = String(decoding: data, as: UTF8.self)
            var text = tail.value + chunk
            if text.count > 6000 { text = String(text.suffix(6000)) }
            tail.value = text
            onOutput(chunk)
        }

        let pipe = self.pipe
        process.terminationHandler = { proc in
            // Give the readability handler a beat to deliver the last bytes.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                pipe.fileHandleForReading.readabilityHandler = nil
                onExit(proc.terminationStatus, tail.value)
            }
        }
        try process.run()
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}
