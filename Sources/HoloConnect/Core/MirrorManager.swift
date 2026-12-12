import Foundation
import Observation

enum MirrorQuality: String, CaseIterable, Identifiable {
    case efficient, balanced, crisp
    var id: String { rawValue }

    var title: String {
        switch self {
        case .efficient: "Efficient"
        case .balanced: "Balanced"
        case .crisp: "Crisp"
        }
    }

    var arguments: [String] {
        switch self {
        case .efficient: ["--max-size=1024", "--video-bit-rate=4M", "--max-fps=30"]
        case .balanced: ["--max-size=1600", "--video-bit-rate=8M", "--max-fps=60"]
        case .crisp: ["--video-bit-rate=16M", "--max-fps=60"]
        }
    }
}

enum MirrorKind: Hashable {
    case screen
    case app(package: String, name: String)
    case camera(front: Bool)
    case desktop

    var title: String {
        switch self {
        case .screen: "Screen"
        case .app(_, let name): name
        case .camera(let front): front ? "Front Camera" : "Camera"
        case .desktop: "Desktop Mode"
        }
    }

    var symbol: String {
        switch self {
        case .screen: "smartphone"
        case .app: "app.badge.fill"
        case .camera: "camera.fill"
        case .desktop: "display"
        }
    }
}

@MainActor @Observable
final class MirrorSession: Identifiable {
    let id = UUID()
    let kind: MirrorKind
    let deviceID: String
    let deviceName: String
    let startedAt = Date()
    fileprivate var process: StreamingProcess?
    fileprivate var native: NativeMirror?
    fileprivate var stoppedByUser = false

    init(kind: MirrorKind, deviceID: String, deviceName: String) {
        self.kind = kind
        self.deviceID = deviceID
        self.deviceName = deviceName
    }
}

/// Launches and tracks scrcpy windows: the phone screen, single apps on a
/// virtual display, the camera, or a large desktop-style display.
@MainActor @Observable
final class MirrorManager {
    private(set) var sessions: [MirrorSession] = []
    var lastError: String?
    var scrcpyPath: String?
    var scrcpyVersion: String?
    /// Called when the mirror window's screenshot button is used.
    var onScreenshot: (() -> Void)?
    /// Supplies apps and icons for the desktop launcher (desktop and app windows).
    var makeLauncherContext: ((Device) -> MirrorLauncherContext?)?

    /// Draw the phone inside holo.connect (like iPhone Mirroring) instead of a separate scrcpy window.
    var useNativeWindow = MirrorManager.flag("mirror.native", true) {
        didSet { UserDefaults.standard.set(useNativeWindow, forKey: "mirror.native") }
    }

    var quality = MirrorQuality(rawValue: UserDefaults.standard.string(forKey: "mirror.quality") ?? "") ?? .balanced {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "mirror.quality") }
    }
    var forwardAudio = MirrorManager.flag("mirror.audio", true) {
        didSet { UserDefaults.standard.set(forwardAudio, forKey: "mirror.audio") }
    }
    var turnScreenOff = MirrorManager.flag("mirror.screenOff", false) {
        didSet { UserDefaults.standard.set(turnScreenOff, forKey: "mirror.screenOff") }
    }
    var stayAwake = MirrorManager.flag("mirror.stayAwake", true) {
        didSet { UserDefaults.standard.set(stayAwake, forKey: "mirror.stayAwake") }
    }
    var alwaysOnTop = MirrorManager.flag("mirror.onTop", false) {
        didSet { UserDefaults.standard.set(alwaysOnTop, forKey: "mirror.onTop") }
    }
    var borderless = MirrorManager.flag("mirror.borderless", false) {
        didSet { UserDefaults.standard.set(borderless, forKey: "mirror.borderless") }
    }
    var showTouches = MirrorManager.flag("mirror.showTouches", false) {
        didSet { UserDefaults.standard.set(showTouches, forKey: "mirror.showTouches") }
    }
    /// Desktop Mode opens apps as resizable windows.
    var desktopFreeform = MirrorManager.flag("mirror.freeform", true) {
        didSet { UserDefaults.standard.set(desktopFreeform, forKey: "mirror.freeform") }
    }
    var record = MirrorManager.flag("mirror.record", false) {
        didSet { UserDefaults.standard.set(record, forKey: "mirror.record") }
    }

    private static func flag(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    func sessions(for deviceID: String) -> [MirrorSession] {
        sessions.filter { $0.deviceID == deviceID }
    }

    func isMirroringScreen(_ deviceID: String) -> Bool {
        sessions.contains { $0.deviceID == deviceID && $0.kind == .screen }
    }

    func start(_ kind: MirrorKind, on device: Device) {
        guard let scrcpyPath else {
            lastError = "Install scrcpy to mirror your phone."
            return
        }
        // Only one screen mirror per phone; bring focus back to it instead.
        if kind == .screen, let existing = sessions.first(where: { $0.deviceID == device.id && $0.kind == .screen }) {
            existing.native?.focus()
            return
        }

        // Recording needs scrcpy's own window; everything else runs natively in holo.connect.
        if useNativeWindow, !record, let adbPath = ToolPaths.adb, let version = scrcpyVersion,
           let server = Self.serverPath(for: scrcpyPath) {
            startNative(kind, on: device, adbPath: adbPath, serverPath: server, version: version)
            return
        }

        let session = MirrorSession(kind: kind, deviceID: device.id, deviceName: device.name)
        let title = kind == .screen ? device.name : "\(kind.title) — \(device.name)"
        var args = ["--serial=\(device.serial)", "--window-title=\(title)"]
        args += quality.arguments
        if alwaysOnTop { args.append("--always-on-top") }
        if borderless { args.append("--window-borderless") }

        switch kind {
        case .screen:
            if turnScreenOff { args.append("--turn-screen-off") }
            if stayAwake { args.append("--stay-awake") }
            if showTouches { args.append("--show-touches") }
            if !forwardAudio { args.append("--no-audio") }
        case .app(let package, _):
            args += ["--new-display", "--start-app=\(package)"]
            if !forwardAudio { args.append("--no-audio") }
        case .camera(let front):
            args += ["--video-source=camera", "--camera-facing=\(front ? "front" : "back")", "--no-control"]
            args.append(forwardAudio ? "--audio-source=mic" : "--no-audio")
        case .desktop:
            args += ["--new-display=1920x1080/200"]
            if stayAwake { args.append("--stay-awake") }
            if !forwardAudio { args.append("--no-audio") }
        }

        if record {
            let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
            let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: ".")
            let url = TransferManager.uniqueURL(in: movies, name: "\(device.name) \(stamp).mp4")
            args.append("--record=\(url.path)")
        }

        let process = StreamingProcess(executable: scrcpyPath, arguments: args)
        session.process = process
        sessions.append(session)
        lastError = nil

        do {
            try process.start(onExit: { status, output in
                Task { @MainActor in self.ended(session, status: status, output: output) }
            })
        } catch {
            sessions.removeAll { $0.id == session.id }
            lastError = error.localizedDescription
        }
    }

    func stop(_ session: MirrorSession) {
        session.stoppedByUser = true
        session.process?.terminate()
        session.native?.close()
    }

    // MARK: Native (in-app) mirroring

    private func startNative(_ kind: MirrorKind, on device: Device, adbPath: String, serverPath: String, version: String) {
        var options = MirrorConnection.Options(serial: device.serial, adbPath: adbPath, serverPath: serverPath, version: version)
        switch quality {
        case .efficient: (options.maxSize, options.bitRate, options.maxFPS) = (1024, 4_000_000, 30)
        case .balanced: (options.maxSize, options.bitRate, options.maxFPS) = (1600, 8_000_000, 60)
        case .crisp: (options.maxSize, options.bitRate, options.maxFPS) = (0, 16_000_000, 60)
        }
        options.audio = forwardAudio && device.info.sdk >= 30
        options.stayAwake = stayAwake
        options.showTouches = showTouches
        switch kind {
        case .screen: break
        case .app:
            options.newDisplay = ""
            options.imePolicy = "local"
        case .desktop:
            options.newDisplay = "1920x1080/200"
            options.imePolicy = "local"
            options.flexDisplay = true
        case .camera(let front):
            options.camera = (facing: front ? "front" : "back", size: nil)
            options.control = false
        }

        let session = MirrorSession(kind: kind, deviceID: device.id, deviceName: device.name)
        let usesLauncher: Bool = switch kind { case .desktop, .app: true; default: false }
        let mirror = NativeMirror(kind: kind, device: device, options: options,
                                  turnScreenOff: kind == .screen && turnScreenOff, alwaysOnTop: alwaysOnTop,
                                  launcher: usesLauncher ? makeLauncherContext?(device) : nil,
                                  freeform: kind == .desktop && desktopFreeform)
        mirror.onScreenshot = { [weak self] in self?.onScreenshot?() }
        mirror.onEnd = { [weak self, weak session] _ in
            guard let self, let session else { return }
            self.sessions.removeAll { $0.id == session.id }
        }
        session.native = mirror
        sessions.append(session)
        lastError = nil
        Task { await mirror.start() }
    }

    /// scrcpy's device-side server ships next to the scrcpy binary (Homebrew: share/scrcpy/scrcpy-server).
    static func serverPath(for scrcpy: String) -> String? {
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["SCRCPY_SERVER_PATH"] { candidates.append(env) }
        for binary in [URL(fileURLWithPath: scrcpy).resolvingSymlinksInPath(), URL(fileURLWithPath: scrcpy)] {
            let prefix = binary.deletingLastPathComponent().deletingLastPathComponent()
            candidates.append(prefix.appendingPathComponent("share/scrcpy/scrcpy-server").path)
        }
        candidates += ["/opt/homebrew/share/scrcpy/scrcpy-server", "/usr/local/share/scrcpy/scrcpy-server"]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    func stopAll() {
        sessions.forEach(stop)
    }

    private func ended(_ session: MirrorSession, status: Int32, output: String) {
        sessions.removeAll { $0.id == session.id }
        guard !session.stoppedByUser, status != 0 else { return }
        lastError = Self.friendlyError(output, kind: session.kind)
    }

    static func friendlyError(_ output: String, kind: MirrorKind) -> String {
        let text = output.lowercased()
        if text.contains("could not find any adb device") || text.contains("device not found") {
            return "Your phone disconnected before mirroring could start."
        }
        if text.contains("new-display") || text.contains("virtual display") {
            return "Opening apps in their own window needs Android 10 or later."
        }
        if text.contains("camera") && (text.contains("not supported") || text.contains("android 12")) {
            return "Camera mirroring needs Android 12 or later."
        }
        if text.contains("unrecognized option") || text.contains("unknown option") {
            return "Your version of scrcpy is too old for this. Update it with “brew upgrade scrcpy”."
        }
        if let line = output.split(whereSeparator: \.isNewline).last(where: { $0.contains("ERROR") }) {
            return line.replacingOccurrences(of: "ERROR:", with: "").trimmingCharacters(in: .whitespaces)
        }
        return "\(kind.title) mirroring stopped unexpectedly."
    }
}
