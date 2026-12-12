@preconcurrency import AVFoundation
import Foundation
import Observation

/// Talk on phone calls with the Mac's microphone and speakers.
///
/// macOS doesn't let apps carry Bluetooth call audio (the SCO voice link is refused), so the call's
/// sound travels over the adb connection (USB or Wi-Fi) instead. A small helper runs on the phone as
/// the shell user, which on Android 13+ may hear a call's other party and play sound into the call
/// (see android/call-audio). Here the other party plays through the Mac, and the Mac's microphone
/// goes into the call, with Apple's voice processing (echo cancellation) in between.
@MainActor @Observable
final class CallAudioRoute {
    enum State: Equatable {
        case off
        case starting
        case live
        case failed(String)
    }

    private(set) var state: State = .off
    var micMuted = false {
        didSet { engine?.micMuted.value = micMuted }
    }

    /// The call's sound is (or is about to be) on this Mac.
    var isOnMac: Bool { state == .live || state == .starting }

    var failure: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    /// Tries left for a call the phone hadn't entered yet.
    @ObservationIgnored private var earlyRetries = 0
    @ObservationIgnored private var lastFailureWasEarly = false

    /// The last attempt came a moment before the phone was in the call; try again.
    var shouldRetry: Bool {
        if case .failed = state { return lastFailureWasEarly && earlyRetries > 0 }
        return false
    }

    @ObservationIgnored private var session: CallAudioSession?
    @ObservationIgnored private var engine: CallAudioEngine?
    @ObservationIgnored private var generation = 0

    func start(adbPath: String, serial: String) {
        if state == .live || state == .starting { return }
        if !shouldRetry { earlyRetries = 6 } else { earlyRetries -= 1 }
        lastFailureWasEarly = false
        generation += 1
        let attempt = generation
        state = .starting
        micMuted = false
        Task {
            do {
                guard await Self.microphoneAllowed() else {
                    throw CallAudioError("Allow holo.connect to use the microphone in System Settings › Privacy & Security › Microphone.")
                }
                let session = try await CallAudioSession.open(adbPath: adbPath, serial: serial)
                guard attempt == generation else { session.close(); return }
                // Echo cancellation first; without it if this Mac's audio setup refuses it.
                var started: CallAudioEngine?
                var lastError: Error?
                for setup in [CallAudioEngine.Setup.voiceProcessing, .plain] {
                    let candidate = CallAudioEngine(setup: setup)
                    do {
                        try candidate.start(send: { data in session.send(data) })
                        started = candidate
                        break
                    } catch {
                        lastError = error
                        HandsFreeLog.write("call audio: \(setup.rawValue) setup failed: \(error.localizedDescription)")
                    }
                }
                guard let engine = started else {
                    session.close()
                    throw CallAudioError("Couldn’t use this Mac’s microphone and speakers (\(lastError?.localizedDescription ?? "unknown error")).")
                }
                let route = self
                session.onEnd = { [weak route] in
                    Task { @MainActor in route?.ended(attempt) }
                }
                session.startReading { data in engine.play(data) }
                self.session = session
                self.engine = engine
                state = .live
                HandsFreeLog.write("call audio: on this Mac (\(session.ways), \(engine.setup.rawValue))")
            } catch {
                guard attempt == generation else { return }
                lastFailureWasEarly = (error as? CallAudioError)?.tooEarly == true
                state = .failed(error.localizedDescription)
                HandsFreeLog.write("call audio: couldn’t start: \(error.localizedDescription)")
            }
        }
    }

    /// Hands the call's sound back to the phone.
    func stop() {
        generation += 1
        teardown()
        state = .off
    }

    private func ended(_ attempt: Int) {
        guard attempt == generation else { return }
        teardown()
        state = .off
        HandsFreeLog.write("call audio: back on the phone")
    }

    private func teardown() {
        engine?.stop()
        engine = nil
        session?.close()
        session = nil
    }

    private static func microphoneAllowed() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}

struct CallAudioError: LocalizedError {
    let message: String
    /// The phone wasn't in a call yet (a call that's still being placed): worth trying again.
    var tooEarly = false
    init(_ message: String, tooEarly: Bool = false) {
        self.message = message
        self.tooEarly = tooEarly
    }
    var errorDescription: String? { message }
}

// MARK: - Connection to the phone-side helper

/// Runs the helper on the phone and carries 16 kHz mono 16-bit PCM both ways.
final class CallAudioSession: @unchecked Sendable {
    static let chunkBytes = 640  // 20 ms

    /// How the phone hears and speaks into the call (from the helper's OK line).
    let ways: String
    var onEnd: (@Sendable () -> Void)?

    private let socket: TunnelSocket
    private let helper: StreamingProcess
    private let adbPath: String
    private let serial: String
    private let port: UInt16
    private let closed = Box(false)
    private let uplink = DispatchQueue(label: "holo.callaudio.uplink")

    private init(ways: String, socket: TunnelSocket, helper: StreamingProcess, adbPath: String, serial: String, port: UInt16) {
        self.ways = ways
        self.socket = socket
        self.helper = helper
        self.adbPath = adbPath
        self.serial = serial
        self.port = port
    }

    static func open(adbPath: String, serial: String) async throws -> CallAudioSession {
        guard let jar = Bundle.main.url(forResource: "holo-call-audio", withExtension: "jar") else {
            throw CallAudioError("The call audio helper is missing from holo.connect.")
        }
        let devicePath = "/data/local/tmp/holo-call-audio.jar"
        let push = try await Shell.run(adbPath, ["-s", serial, "push", jar.path, devicePath], timeout: 30)
        guard push.ok else { throw CallAudioError("Couldn’t copy the call audio helper to your phone. \(push.message)") }

        let name = String(format: "holo_call_%08x", UInt32.random(in: 1...0x7FFF_FFFF))
        let forward = try await Shell.run(adbPath, ["-s", serial, "forward", "tcp:0", "localabstract:\(name)"], timeout: 15)
        guard forward.ok, let port = UInt16(forward.out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw CallAudioError("Couldn’t open a connection to your phone. \(forward.message)")
        }
        let removeForward = {
            _ = Task.detached { _ = try? await Shell.run(adbPath, ["-s", serial, "forward", "--remove", "tcp:\(port)"], timeout: 10) }
        }

        let ready = Box(false)
        let helper = StreamingProcess(executable: adbPath, arguments: [
            "-s", serial, "shell", "CLASSPATH=\(devicePath)", "app_process", "/",
            "app.holo.callaudio.CallAudioHelper", name,
        ])
        do {
            try helper.start(onOutput: { chunk in
                for line in chunk.split(separator: "\n") {
                    let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text == "ready" { ready.value = true }
                    if text.hasPrefix("call audio:") { HandsFreeLog.write("phone \(text)") }
                }
            }, onExit: { _, _ in })
        } catch {
            removeForward()
            throw CallAudioError("Couldn’t start the call audio helper on your phone.")
        }

        func fail(_ message: String) -> CallAudioError {
            helper.terminate()
            removeForward()
            return CallAudioError(message)
        }

        // Wait for the helper to listen, then connect through the forward.
        let deadline = Date().addingTimeInterval(10)
        while !ready.value, helper.isRunning, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard ready.value else { throw fail("The call audio helper didn’t start on your phone.") }
        var socket: TunnelSocket?
        for _ in 0..<20 {
            if let connected = TunnelSocket.connect(port: port) { socket = connected; break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let socket else { throw fail("Couldn’t connect to the call audio helper on your phone.") }
        socket.setNoDelay()
        socket.setReadTimeout(6)

        // One status line: "OK <hearing> <speaking>" or "ERR <reason>".
        let line: String? = await Task.detached {
            var bytes: [UInt8] = []
            while bytes.count < 400, let byte = socket.read(1)?.first {
                if byte == 0x0A { return String(decoding: bytes, as: UTF8.self) }
                bytes.append(byte)
            }
            return nil
        }.value
        guard let line else {
            socket.close()
            throw fail("Your phone didn’t answer the call audio request.")
        }
        if line.hasPrefix("ERR ") {
            socket.close()
            let reason = String(line.dropFirst(4))
            var error = fail(Self.explain(reason))
            error.tooEarly = reason.hasPrefix("no call in progress")
            throw error
        }
        guard line.hasPrefix("OK") else {
            socket.close()
            throw fail("Your phone answered the call audio request unexpectedly.")
        }
        socket.setReadTimeout(0)
        return CallAudioSession(ways: String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces),
                                socket: socket, helper: helper, adbPath: adbPath, serial: serial, port: port)
    }

    private static func explain(_ reason: String) -> String {
        if reason.hasPrefix("no call in progress") { return "There’s no call in progress on your phone." }
        if reason.hasPrefix("can't hear") || reason.hasPrefix("can't play") {
            return "Your phone wouldn’t share the call’s sound (\(reason))."
        }
        return reason
    }

    /// Reads the other party's voice until the connection closes.
    func startReading(_ onAudio: @escaping @Sendable (Data) -> Void) {
        let socket = self.socket
        let closed = self.closed
        Thread.detachNewThread { [weak self] in
            while let chunk = socket.read(Self.chunkBytes) {
                onAudio(chunk)
            }
            if !closed.value { self?.onEnd?() }
        }
    }

    /// Sends microphone audio into the call.
    func send(_ data: Data) {
        guard !closed.value else { return }
        let socket = self.socket
        uplink.async { socket.write(data) }
    }

    func close() {
        guard !closed.value else { return }
        closed.value = true
        socket.close()
        helper.terminate()
        let adbPath = self.adbPath, serial = self.serial, port = self.port
        Task.detached { _ = try? await Shell.run(adbPath, ["-s", serial, "forward", "--remove", "tcp:\(port)"], timeout: 10) }
    }
}

// MARK: - The Mac's speakers and microphone

/// Plays the call through the Mac and captures the Mac's microphone for it, with voice processing
/// (echo cancellation and noise suppression), so the caller doesn't hear themselves.
final class CallAudioEngine: @unchecked Sendable {
    /// How the engine is set up. Voice processing (echo cancellation) is best, but it builds its
    /// own combined device from the default input and output, which some setups refuse.
    enum Setup: String, CaseIterable, Sendable {
        /// Voice processing, with the output side created before it's turned on.
        case voiceProcessing
        /// Voice processing turned on first.
        case voiceProcessingFirst
        /// No voice processing: fine with headphones, may echo on speakers.
        case plain
    }

    let micMuted = Box(false)
    let setup: Setup

    init(setup: Setup = .voiceProcessing) { self.setup = setup }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let wireFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?
    /// Buffers waiting to play; beyond a few, new ones are dropped to keep the call live.
    private let queued = Box(0)
    private static let maxQueued = 10  // 200 ms

    func start(send: @escaping @Sendable (Data) -> Void) throws {
        if setup == .voiceProcessing {
            _ = engine.outputNode
            _ = engine.mainMixerNode
        }
        let input = engine.inputNode
        if setup != .plain {
            try input.setVoiceProcessingEnabled(true)
            if #available(macOS 14.0, *) {
                // Don't turn the rest of the Mac's sound right down while talking.
                input.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
            }
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)

        let micFormat = input.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: micFormat, to: wireFormat) else {
            throw CallAudioError("unsupported microphone format")
        }
        converter.downmix = true
        self.converter = converter
        let muted = micMuted
        input.installTap(onBus: 0, bufferSize: 960, format: micFormat) { [weak self] buffer, _ in
            guard let self, let data = self.convert(buffer) else { return }
            send(muted.value ? Data(count: data.count) : data)
        }
        engine.prepare()
        try engine.start()
        player.play()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        if setup != .plain { try? engine.inputNode.setVoiceProcessingEnabled(false) }
    }

    /// Diagnostics (`-callAudioSelfTest YES`): tries each setup for a moment with silent audio,
    /// logs which start and whether the microphone delivers, then quits.
    static func runSelfTest() {
        HandsFreeLog.write("self-test: \(AudioDevices.describeDefaults())")
        Task.detached {
            for setup in Setup.allCases {
                let engine = CallAudioEngine(setup: setup)
                let bytes = Box(0)
                do {
                    try engine.start(send: { data in bytes.value += data.count })
                    for _ in 0..<50 { engine.play(Data(count: CallAudioSession.chunkBytes)) }
                    try? await Task.sleep(for: .seconds(1.5))
                    engine.stop()
                    HandsFreeLog.write("self-test \(setup.rawValue): started, mic \(bytes.value) bytes in 1.5 s")
                } catch {
                    HandsFreeLog.write("self-test \(setup.rawValue): failed: \(error.localizedDescription)")
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            exit(0)
        }
    }

    /// Plays 16 kHz mono 16-bit PCM from the call.
    func play(_ data: Data) {
        let frames = data.count / 2
        guard frames > 0, queued.value < Self.maxQueued,
              let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(frames)),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { raw in
            for i in 0..<frames {
                samples[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            }
        }
        let queued = self.queued
        queued.value += 1
        player.scheduleBuffer(buffer) { queued.value -= 1 }
    }

    /// The microphone's audio as 16 kHz mono 16-bit PCM.
    private func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        guard let converter, buffer.frameLength > 0 else { return nil }
        let ratio = wireFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: wireFormat, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if fed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, out.frameLength > 0, let channel = out.int16ChannelData else { return nil }
        return Data(bytes: channel[0], count: Int(out.frameLength) * 2)
    }
}

// MARK: - Default audio devices (diagnostics)

enum AudioDevices {
    static func describeDefaults() -> String {
        func device(_ selector: AudioObjectPropertySelector) -> AudioDeviceID {
            var id = AudioDeviceID(0)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
            return id
        }
        func describe(_ id: AudioDeviceID) -> String {
            var name: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name)
            var rate = Float64(0)
            size = UInt32(MemoryLayout<Float64>.size)
            address.mSelector = kAudioDevicePropertyNominalSampleRate
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate)
            return "\(name?.takeRetainedValue() as String? ?? "?") @ \(Int(rate)) Hz"
        }
        return "input \(describe(device(kAudioHardwarePropertyDefaultInputDevice))), " +
            "output \(describe(device(kAudioHardwarePropertyDefaultOutputDevice)))"
    }
}
