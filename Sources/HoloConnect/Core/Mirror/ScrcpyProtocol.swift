import Darwin
import Foundation

// A native client for the scrcpy server protocol (matched to scrcpy 5.x).
// Reference: scrcpy doc/develop.md, app/src/control_msg.c, app/src/demuxer.c.

enum Android {
    // Key events
    static let keyDown: UInt8 = 0
    static let keyUp: UInt8 = 1
    // Motion events
    static let motionDown: UInt8 = 0
    static let motionUp: UInt8 = 1
    static let motionMove: UInt8 = 2
    static let buttonPrimary: UInt32 = 1
    // Meta state
    static let metaShift: UInt32 = 0x01
    static let metaAlt: UInt32 = 0x02
    static let metaCtrl: UInt32 = 0x1000
    // Key codes
    static let home: UInt32 = 3
    static let back: UInt32 = 4
    static let dpadUp: UInt32 = 19
    static let dpadDown: UInt32 = 20
    static let dpadLeft: UInt32 = 21
    static let dpadRight: UInt32 = 22
    static let volumeUp: UInt32 = 24
    static let volumeDown: UInt32 = 25
    static let power: UInt32 = 26
    static let tab: UInt32 = 61
    static let space: UInt32 = 62
    static let enter: UInt32 = 66
    static let del: UInt32 = 67
    static let pageUp: UInt32 = 92
    static let pageDown: UInt32 = 93
    static let forwardDel: UInt32 = 112
    static let moveHome: UInt32 = 122
    static let moveEnd: UInt32 = 123
    static let appSwitch: UInt32 = 187
}

/// Client → device control messages, serialized exactly like scrcpy's control_msg.c.
enum ControlMessage {
    static let pointerGenericFinger: UInt64 = UInt64(bitPattern: -2)

    static func keycode(_ action: UInt8, _ keycode: UInt32, repeatCount: UInt32 = 0, meta: UInt32 = 0) -> Data {
        var d = Data([0, action])
        d.appendBE(keycode)
        d.appendBE(repeatCount)
        d.appendBE(meta)
        return d
    }

    static func text(_ text: String) -> Data {
        var d = Data([1])
        d.appendString(text, maxBytes: 300)
        return d
    }

    static func touch(_ action: UInt8, pointer: UInt64, x: Int32, y: Int32, width: UInt16, height: UInt16,
                      pressure: Float, actionButton: UInt32, buttons: UInt32) -> Data {
        var d = Data([2, action])
        d.appendBE(pointer)
        d.appendPosition(x: x, y: y, width: width, height: height)
        let p = UInt32(max(0, min(1, pressure)) * 65_536)
        d.appendBE(UInt16(min(p, 0xFFFF)))
        d.appendBE(actionButton)
        d.appendBE(buttons)
        return d
    }

    /// Scroll amounts are in "notches", accepted in [-16, 16].
    static func scroll(x: Int32, y: Int32, width: UInt16, height: UInt16, horizontal: Float, vertical: Float) -> Data {
        func fixed(_ v: Float) -> UInt16 {
            let normalized = max(-1, min(1, v / 16))
            let i = Int32(normalized * 32_768)
            return UInt16(bitPattern: Int16(max(-0x8000, min(0x7FFF, i))))
        }
        var d = Data([3])
        d.appendPosition(x: x, y: y, width: width, height: height)
        d.appendBE(fixed(horizontal))
        d.appendBE(fixed(vertical))
        d.appendBE(UInt32(0))
        return d
    }

    static func backOrScreenOn(_ action: UInt8) -> Data { Data([4, action]) }
    static let expandNotifications = Data([5])
    static let expandSettings = Data([6])
    static let collapsePanels = Data([7])
    static func getClipboard(cut: Bool) -> Data { Data([8, cut ? 2 : 1]) }

    static func setClipboard(sequence: UInt64, text: String, paste: Bool) -> Data {
        var d = Data([9])
        d.appendBE(sequence)
        d.append(paste ? 1 : 0)
        d.appendString(text, maxBytes: (1 << 18) - 14)
        return d
    }

    static func displayPower(_ on: Bool) -> Data { Data([10, on ? 1 : 0]) }
    static let rotateDevice = Data([11])

    static func startApp(_ name: String) -> Data {
        var bytes = Array(name.utf8.prefix(255))
        while !bytes.isEmpty, String(bytes: bytes, encoding: .utf8) == nil { bytes.removeLast() }
        return Data([16, UInt8(bytes.count)] + bytes)
    }

    static let resetVideo = Data([17])

    /// Resizes a flexible virtual display (requires `flex_display=true`).
    static func resizeDisplay(width: Int, height: Int) -> Data {
        var d = Data([21])
        d.appendBE(UInt16(clamping: width))
        d.appendBE(UInt16(clamping: height))
        return d
    }
}

private extension Data {
    mutating func appendBE(_ v: UInt16) { append(contentsOf: [UInt8(v >> 8), UInt8(v & 0xFF)]) }
    mutating func appendBE(_ v: UInt32) { for shift in stride(from: 24, through: 0, by: -8) { append(UInt8((v >> UInt32(shift)) & 0xFF)) } }
    mutating func appendBE(_ v: UInt64) { for shift in stride(from: 56, through: 0, by: -8) { append(UInt8((v >> UInt64(shift)) & 0xFF)) } }

    mutating func appendPosition(x: Int32, y: Int32, width: UInt16, height: UInt16) {
        appendBE(UInt32(bitPattern: x))
        appendBE(UInt32(bitPattern: y))
        appendBE(width)
        appendBE(height)
    }

    /// u32 length + UTF-8 bytes, truncated on a character boundary.
    mutating func appendString(_ text: String, maxBytes: Int) {
        var bytes: [UInt8] = []
        for scalar in text.unicodeScalars {
            let encoded = Array(String(scalar).utf8)
            if bytes.count + encoded.count > maxBytes { break }
            bytes += encoded
        }
        appendBE(UInt32(bytes.count))
        append(contentsOf: bytes)
    }
}

extension Data {
    func readBE32(_ offset: Int) -> UInt32 {
        var v: UInt32 = 0
        for i in 0..<4 { v = (v << 8) | UInt32(self[startIndex + offset + i]) }
        return v
    }

    func readBE64(_ offset: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(self[startIndex + offset + i]) }
        return v
    }
}

// MARK: - Socket

/// A blocking TCP socket to the adb forward tunnel on localhost.
final class TunnelSocket: @unchecked Sendable {
    private let fd: Int32
    private let closed = Box(false)

    private init(fd: Int32) { self.fd = fd }

    static func connect(port: UInt16) -> TunnelSocket? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else {
            Darwin.close(fd)
            return nil
        }
        return TunnelSocket(fd: fd)
    }

    func setReadTimeout(_ seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    func setNoDelay() {
        var on: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Reads exactly `count` bytes, or nil on EOF/error.
    func read(_ count: Int) -> Data? {
        guard count > 0 else { return Data() }
        var buffer = [UInt8](repeating: 0, count: count)
        var received = 0
        while received < count {
            let n = buffer.withUnsafeMutableBytes { raw in
                recv(fd, raw.baseAddress! + received, count - received, 0)
            }
            if n <= 0 { return nil }
            received += n
        }
        return Data(buffer)
    }

    @discardableResult
    func write(_ data: Data) -> Bool {
        guard !closed.value else { return false }
        return data.withUnsafeBytes { raw -> Bool in
            var sent = 0
            while sent < data.count {
                let n = send(fd, raw.baseAddress! + sent, data.count - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    func close() {
        guard !closed.value else { return }
        closed.value = true
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
    }
}

// MARK: - Connection

/// Runs scrcpy's server on the phone and speaks its protocol directly,
/// so the video can be drawn inside holo.connect instead of a separate scrcpy window.
final class MirrorConnection: @unchecked Sendable {
    struct Options {
        var serial: String
        var adbPath: String
        var serverPath: String
        var version: String
        var maxSize = 0
        var bitRate = 8_000_000
        var maxFPS = 60
        var video = true
        var audio = true
        var control = true
        /// false keeps the phone's screen off (for background services like clipboard sync).
        var powerOn = true
        /// Lets the client resize a virtual display to fit its window.
        var flexDisplay = false
        var stayAwake = false
        var showTouches = false
        var newDisplay: String?
        var camera: (facing: String, size: String?)?
        var logLevel = "info"
        /// Where the phone's on-screen keyboard appears for a virtual display ("local" = inside it).
        var imePolicy: String?
    }

    struct VideoPacket {
        let data: Data
        let isConfig: Bool
        let isKeyFrame: Bool
    }

    enum Failure: LocalizedError {
        case setup(String)
        var errorDescription: String? {
            switch self { case .setup(let message): message }
        }
    }

    let options: Options
    // Callbacks arrive on background threads.
    var onSessionSize: ((Int, Int) -> Void)?
    var onVideoPacket: ((VideoPacket) -> Void)?
    var onAudioPacket: ((Data) -> Void)?
    var onAudioDisabled: (() -> Void)?
    var onClipboard: ((String) -> Void)?
    var onEnd: ((String?) -> Void)?
    /// The phone-side service's log output, for diagnostics.
    var onServerLog: ((String) -> Void)?

    private(set) var deviceName = ""
    /// The id of the virtual display created for `newDisplay`, once the server reports it.
    var virtualDisplayID: Int? { displayID.value }
    private let displayID = Box<Int?>(nil)
    private var server: StreamingProcess?
    private var forwardPort: UInt16 = 0
    private var video: TunnelSocket?
    private var audio: TunnelSocket?
    private var control: TunnelSocket?
    private let writeQueue = DispatchQueue(label: "holo.mirror.control")
    private let ended = Box(false)
    private let stopping = Box(false)

    init(options: Options) { self.options = options }

    func start() async throws {
        let adb = options.adbPath
        let serial = options.serial
        let scid = String(format: "%08x", UInt32.random(in: 1...0x7FFF_FFFF))
        // A file of our own per session: scrcpy (and its --list-apps lookups) reuse the
        // standard path and delete it on start, which would pull the rug from under us.
        // The server deletes this copy itself once it's running.
        let devicePath = "/data/local/tmp/holo-server-\(scid).jar"

        let push = try await Shell.run(adb, ["-s", serial, "push", options.serverPath, devicePath], timeout: 60)
        guard push.ok else { throw Failure.setup("Couldn’t copy the mirroring service to your phone. \(push.message)") }

        let forward = try await Shell.run(adb, ["-s", serial, "forward", "tcp:0", "localabstract:scrcpy_\(scid)"], timeout: 15)
        guard forward.ok, let port = UInt16(forward.out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw Failure.setup("Couldn’t open a connection to your phone. \(forward.message)")
        }
        forwardPort = port

        var params = ["scid=\(scid)", "log_level=\(options.logLevel)", "tunnel_forward=true"]
        if options.video {
            params += ["video_codec=h264", "video_bit_rate=\(options.bitRate)", "max_fps=\(options.maxFPS)"]
            if options.maxSize > 0 { params.append("max_size=\(options.maxSize)") }
        } else {
            params.append("video=false")
        }
        if !options.powerOn { params.append("power_on=false") }
        if options.flexDisplay { params.append("flex_display=true") }
        params.append(options.audio ? "audio_codec=raw" : "audio=false")
        if !options.control { params.append("control=false") }
        if options.stayAwake { params.append("stay_awake=true") }
        if options.showTouches { params.append("show_touches=true") }
        if let display = options.newDisplay { params.append("new_display=\(display)") }
        if let ime = options.imePolicy { params.append("display_ime_policy=\(ime)") }
        if let camera = options.camera {
            params += ["video_source=camera", "camera_facing=\(camera.facing)"]
            if let size = camera.size { params.append("camera_size=\(size)") }
            if options.audio { params.append("audio_source=mic") }
        }

        let server = StreamingProcess(executable: adb, arguments: [
            "-s", serial, "shell", "CLASSPATH=\(devicePath)", "app_process", "/",
            "com.genymobile.scrcpy.Server", options.version,
        ] + params)
        self.server = server
        let displayID = self.displayID
        try server.start(onOutput: { [weak self] chunk in
            if let id = chunk.firstMatch(#"New display: .*\(id=(\d+)\)"#)?.first.flatMap({ Int($0) }) {
                displayID.value = id
            }
            self?.onServerLog?(chunk)
        }, onExit: { [weak self] status, output in
            self?.finish(Self.serverError(output, status: status))
        })

        try await connectSockets()
        startReaders()
    }

    func send(_ message: Data) {
        guard let control else { return }
        writeQueue.async { control.write(message) }
    }

    func stop() {
        stopping.value = true
        video?.close()
        audio?.close()
        control?.close()
        server?.terminate()
        let adb = options.adbPath, serial = options.serial, port = forwardPort
        if port > 0 {
            Task.detached { _ = try? await Shell.run(adb, ["-s", serial, "forward", "--remove", "tcp:\(port)"], timeout: 10) }
        }
        finish(nil)
    }

    // MARK: Setup

    private func connectSockets() async throws {
        enum Channel { case video, audio, control }
        var channels: [Channel] = []
        if options.video { channels.append(.video) }
        if options.audio { channels.append(.audio) }
        if options.control { channels.append(.control) }
        guard !channels.isEmpty else { throw Failure.setup("Nothing to connect.") }

        // The forward tunnel accepts connections before the server listens,
        // so wait until the server's "dummy byte" actually arrives.
        var first: TunnelSocket?
        for _ in 0..<100 {
            if ended.value { throw Failure.setup(lastError ?? "The mirroring service stopped.") }
            if let socket = TunnelSocket.connect(port: forwardPort) {
                socket.setReadTimeout(2)
                if socket.read(1) != nil {
                    first = socket
                    break
                }
                socket.close()
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let first else { throw Failure.setup("Your phone didn’t respond. Unlock it and try again.") }
        first.setReadTimeout(0)

        for (index, channel) in channels.enumerated() {
            let socket: TunnelSocket
            if index == 0 {
                socket = first
            } else {
                guard let next = TunnelSocket.connect(port: forwardPort) else { throw Failure.setup("Couldn’t open a connection to your phone.") }
                socket = next
            }
            switch channel {
            case .video: video = socket
            case .audio: audio = socket
            case .control:
                socket.setNoDelay()
                control = socket
            }
        }

        guard let meta = first.read(64) else { throw Failure.setup("The mirroring service closed unexpectedly.") }
        let nameBytes = meta.prefix { $0 != 0 }
        deviceName = String(decoding: nameBytes, as: UTF8.self)
    }

    private func startReaders() {
        if let video {
            Thread.detachNewThread { [weak self] in self?.readVideo(video) }
        }
        if let audio {
            Thread.detachNewThread { [weak self] in self?.readAudio(audio) }
        }
        if let control {
            Thread.detachNewThread { [weak self] in self?.readDeviceMessages(control) }
        }
    }

    // MARK: Readers

    private func readVideo(_ socket: TunnelSocket) {
        guard let codec = socket.read(4)?.readBE32(0) else { return finish("The video stream ended.") }
        guard codec == 0x6832_3634 else { // "h264"
            return finish(codec == 1 ? "Your phone couldn’t start screen capture." : "Unsupported video format.")
        }
        while let header = socket.read(12) {
            if header[header.startIndex] & 0x80 != 0 {
                // Session packet: a new capture size (e.g. after rotation).
                onSessionSize?(Int(header.readBE32(4)), Int(header.readBE32(8)))
                continue
            }
            let flags = header.readBE64(0)
            let length = Int(header.readBE32(8))
            guard length > 0, length < 64 * 1024 * 1024, let payload = socket.read(length) else { break }
            onVideoPacket?(VideoPacket(data: payload,
                                       isConfig: flags & (1 << 62) != 0,
                                       isKeyFrame: flags & (1 << 61) != 0))
        }
        finish(stopping.value ? nil : "Your phone disconnected.")
    }

    private func readAudio(_ socket: TunnelSocket) {
        guard let codec = socket.read(4)?.readBE32(0) else { return }
        guard codec == 0x0072_6177 else { // "raw"
            onAudioDisabled?()
            return
        }
        while let header = socket.read(12) {
            let length = Int(header.readBE32(8))
            guard length >= 0, length < 16 * 1024 * 1024, let payload = socket.read(length) else { break }
            if header.readBE64(0) & (1 << 62) == 0 { onAudioPacket?(payload) }
        }
    }

    private func readDeviceMessages(_ socket: TunnelSocket) {
        defer { if video == nil { finish(stopping.value ? nil : "Your phone disconnected.") } }
        while let type = socket.read(1)?.first {
            switch type {
            case 0: // clipboard
                guard let length = socket.read(4)?.readBE32(0), let text = socket.read(Int(length)) else { return }
                onClipboard?(String(decoding: text, as: UTF8.self))
            case 1: // clipboard acknowledgement
                guard socket.read(8) != nil else { return }
            case 2: // UHID output
                guard let head = socket.read(4) else { return }
                let size = Int(head[head.startIndex + 2]) << 8 | Int(head[head.startIndex + 3])
                guard socket.read(size) != nil else { return }
            default:
                return
            }
        }
    }

    // MARK: Teardown

    private var lastError: String?

    private func finish(_ error: String?) {
        if let error { lastError = error }
        guard !ended.value else { return }
        ended.value = true
        video?.close()
        audio?.close()
        control?.close()
        server?.terminate()
        onEnd?(stopping.value ? nil : error)
    }

    private static func serverError(_ output: String, status: Int32) -> String {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        if let line = lines.last(where: { $0.contains("ERROR") || $0.contains("Exception") }) {
            let message = line.replacingOccurrences(of: "[server] ERROR:", with: "").trimmingCharacters(in: .whitespaces)
            if message.contains("INJECT_EVENTS") || message.contains("SecurityException") {
                return "Your phone blocked remote control. On Xiaomi phones, turn on “USB debugging (Security settings)” in Developer options."
            }
            return message
        }
        return status == 0 ? "Mirroring ended." : "The mirroring service stopped unexpectedly."
    }
}
