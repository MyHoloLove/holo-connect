import AppKit
import AVFoundation
import SwiftUI

// MARK: - Session

/// One in-app mirror: a phone-shaped window showing a live, controllable stream.
@MainActor
final class NativeMirror {
    let kind: MirrorKind
    let deviceName: String
    var onEnd: ((String?) -> Void)?
    var onScreenshot: (() -> Void)?

    private let connection: MirrorConnection
    private let assembler = H264Assembler()
    private let chrome: MirrorChromeModel
    private var window: MirrorWindow?
    private var container: MirrorContainerView?
    private var player: PCMPlayer?
    private var videoSize: CGSize
    private var scale: CGFloat = 0.8
    private var clipboardSequence: UInt64 = 0
    private var lastClipboardFromPhone: String?
    private let turnScreenOffOnStart: Bool
    private var freeform: Bool
    private var savedFrame: NSRect?
    private var isClosed = false
    private var resignObserver: NSObjectProtocol?

    init(kind: MirrorKind, device: Device, options: MirrorConnection.Options, turnScreenOff: Bool, alwaysOnTop: Bool,
         launcher: MirrorLauncherContext? = nil, freeform: Bool = false) {
        self.kind = kind
        self.freeform = freeform
        self.deviceName = device.name
        self.connection = MirrorConnection(options: options)
        self.turnScreenOffOnStart = turnScreenOff
        let title = kind == .screen ? device.name : "\(kind.title) — \(device.name)"
        self.chrome = MirrorChromeModel(title: title, canControl: options.control)
        chrome.alwaysOnTop = alwaysOnTop
        chrome.launcher = launcher
        chrome.isDesktop = kind == .desktop
        chrome.canFullScreen = kind != .screen
        chrome.freeform = freeform
        if case .app(let package, let name) = kind {
            chrome.recentApps = [AndroidApp(package: package, isSystem: false, label: name)]
        }
        chrome.screenOff = turnScreenOff

        // Guess the shape until the phone reports the real size.
        switch kind {
        case .desktop: videoSize = CGSize(width: 1920, height: 1080)
        case .camera: videoSize = CGSize(width: 1080, height: 1440)
        default:
            let w = CGFloat(device.info.screenWidth ?? 1080), h = CGFloat(device.info.screenHeight ?? 2400)
            videoSize = CGSize(width: min(w, h), height: max(w, h))
        }
    }

    func start() async {
        showWindow()
        let assembler = self.assembler
        connection.onSessionSize = { [weak self] width, height in
            DispatchQueue.main.async { self?.updateVideoSize(CGSize(width: width, height: height)) }
        }
        connection.onVideoPacket = { [weak self] packet in
            guard let sample = assembler.sampleBuffer(for: packet) else { return }
            let flush = assembler.consumeFormatChange()
            DispatchQueue.main.async { self?.display(sample, flush: flush) }
        }
        if connection.options.audio, let player = PCMPlayer() {
            self.player = player
            connection.onAudioPacket = { player.enqueue($0) }
        }
        connection.onClipboard = { [weak self] text in
            DispatchQueue.main.async { self?.receivedClipboard(text) }
        }
        connection.onEnd = { [weak self] error in
            DispatchQueue.main.async { self?.connectionEnded(error) }
        }

        do {
            try await connection.start()
            if turnScreenOffOnStart { connection.send(ControlMessage.displayPower(false)) }
            if case .app(let package, _) = kind { connection.send(ControlMessage.startApp(package)) }
            if kind == .desktop, freeform { await applyWindowingMode() }
        } catch {
            connectionEnded(error.localizedDescription)
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        if chrome.isFullScreen { NSApp.presentationOptions = [] }
        container?.screen.releaseAllTouches()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        connection.stop()
        player?.stop()
        window?.orderOut(nil)
        window?.close()
        onEnd?(nil)
    }

    func focus() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Window

    private func showWindow() {
        let container = MirrorContainerView(chrome: chrome)
        let dryRun = UserDefaults.standard.bool(forKey: "mirrorDryRun")
        container.screen.send = { [weak self] message in if !dryRun { self?.connection.send(message) } }
        container.screen.canControl = connection.options.control
        container.screen.videoSize = videoSize
        container.screen.onCommand = { [weak self] command in self?.perform(command) }
        container.screen.onEscape = { [weak self] in
            guard let self, self.chrome.launcherVisible else { return false }
            withAnimation(.easeOut(duration: 0.2)) { self.chrome.launcherVisible = false }
            return true
        }
        chrome.perform = { [weak self] command in self?.perform(command) }
        chrome.openApp = { [weak self] app in self?.openApp(app) }

        let size = fittedSize()
        let window = MirrorWindow(contentRect: NSRect(origin: .zero, size: size))
        window.contentView = container
        window.title = chrome.title
        window.level = chrome.alwaysOnTop ? .floating : .normal
        window.onClose = { [weak self] in self?.close() }
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(container.screen)
        NSApp.activate(ignoringOtherApps: true)
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak container] _ in
            MainActor.assumeIsolated { container?.screen.releaseAllTouches() }
        }
        self.window = window
        self.container = container
    }

    private func fittedSize() -> CGSize {
        let visible = (window?.screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let aspect = videoSize.width / max(videoSize.height, 1)
        var height = min(visible.height * 0.92, visible.height * 0.92 * scale)
        var width = height * aspect
        let maxWidth = visible.width * 0.9
        if width > maxWidth {
            width = maxWidth
            height = width / aspect
        }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    private func resizeWindow(animated: Bool) {
        guard let window else { return }
        let size = fittedSize()
        let old = window.frame
        var frame = NSRect(x: old.midX - size.width / 2, y: old.maxY - size.height, width: size.width, height: size.height)
        if let visible = window.screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        window.setFrame(frame, display: true, animate: animated)
        window.invalidateShadow()
    }

    private func updateVideoSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let rotated = (size.width > size.height) != (videoSize.width > videoSize.height)
        videoSize = size
        container?.screen.videoSize = size
        guard !chrome.isFullScreen else { return } // full screen: the display was resized to fit us
        if rotated || window?.frame.size != fittedSize() { resizeWindow(animated: true) }
    }

    private func display(_ sample: CMSampleBuffer, flush: Bool) {
        guard let container else { return }
        container.screen.enqueue(sample, flush: flush)
        if chrome.isLoading {
            withAnimation(.easeOut(duration: 0.35)) {
                chrome.isLoading = false
                // A brand-new desktop is empty (and on some phones stays black): start with the app grid.
                if kind == .desktop, chrome.launcher != nil {
                    chrome.launcherVisible = true
                    chrome.dockVisible = true
                }
            }
            if UserDefaults.standard.bool(forKey: "mirrorSelfTest") { runSelfTest() }
            // Diagnostics: `-mirrorSelfTestApp <package>` opens an app on a new desktop.
            if kind == .desktop, let package = UserDefaults.standard.string(forKey: "mirrorSelfTestApp") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.openApp(AndroidApp(package: package, isSystem: true))
                }
            }
        }
    }

    /// Diagnostics: sends one click through AppKit's real event routing (the cursor doesn't move).
    private func runSelfTest() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let window = self.window, let container = self.container else { return }
            let point = container.convert(NSPoint(x: container.bounds.midX, y: container.bounds.midY), to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            MirrorInputLog.shared.write("SELF-TEST: posting synthetic click at window center")
            if let down = event(.leftMouseDown) { window.sendEvent(down) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                if let up = event(.leftMouseUp) { window.sendEvent(up) }
            }
        }
    }

    private func connectionEnded(_ error: String?) {
        guard !isClosed else { return }
        player?.stop()
        if let error {
            withAnimation { chrome.error = error }
            chrome.isLoading = false
        } else {
            close()
        }
    }

    // MARK: Clipboard

    private func receivedClipboard(_ text: String) {
        lastClipboardFromPhone = text
        guard NSPasteboard.general.string(forType: .string) != text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func pasteFromMac() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        clipboardSequence += 1
        connection.send(ControlMessage.setClipboard(sequence: clipboardSequence, text: text, paste: true))
    }

    // MARK: Commands

    func perform(_ command: MirrorCommand) {
        switch command {
        case .close: close()
        case .back: sendKey(Android.back)
        case .home:
            sendKey(Android.home)
            if chrome.isDesktop, chrome.launcher != nil {
                withAnimation(.easeOut(duration: 0.25)) { chrome.launcherVisible = true }
            }
        case .showApps:
            withAnimation(.easeOut(duration: 0.25)) { chrome.launcherVisible.toggle() }
        case .toggleFullScreen:
            toggleFullScreen()
        case .toggleFreeform:
            freeform.toggle()
            chrome.freeform = freeform
            UserDefaults.standard.set(freeform, forKey: "mirror.freeform")
            Task { await applyWindowingMode() }
        case .recents: sendKey(Android.appSwitch)
        case .power: sendKey(Android.power)
        case .volumeUp: sendKey(Android.volumeUp)
        case .volumeDown: sendKey(Android.volumeDown)
        case .notifications: connection.send(ControlMessage.expandNotifications)
        case .quickSettings: connection.send(ControlMessage.expandSettings)
        case .rotate: connection.send(ControlMessage.rotateDevice)
        case .paste: pasteFromMac()
        case .copy: connection.send(ControlMessage.getClipboard(cut: false))
        case .cut: connection.send(ControlMessage.getClipboard(cut: true))
        case .screenshot: onScreenshot?()
        case .toggleScreen:
            chrome.screenOff.toggle()
            connection.send(ControlMessage.displayPower(!chrome.screenOff))
        case .toggleOnTop:
            chrome.alwaysOnTop.toggle()
            window?.level = chrome.alwaysOnTop ? .floating : .normal
        case .larger:
            scale = min(1, scale + 0.1)
            resizeWindow(animated: true)
        case .smaller:
            scale = max(0.4, scale - 0.1)
            resizeWindow(animated: true)
        case .actualSize:
            scale = 0.8
            resizeWindow(animated: true)
        }
    }

    /// Opens an app on this window's display (the virtual display for desktop/app windows).
    private func openApp(_ app: AndroidApp) {
        if kind == .desktop, freeform, let display = connection.virtualDisplayID {
            // Launch as a resizable window on the desktop display.
            Task {
                let resolved = await shell("cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \(ADB.quote(app.package)) | tail -1")
                let component = resolved?.out.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if component.contains("/") {
                    _ = await shell("am start --display \(display) --windowingMode 5 -n \(ADB.quote(component))")
                } else {
                    connection.send(ControlMessage.startApp(app.package))
                }
            }
        } else {
            connection.send(ControlMessage.startApp(app.package))
        }
        if !chrome.recentApps.contains(where: { $0.package == app.package }) {
            chrome.recentApps.append(app)
            if chrome.recentApps.count > 10 { chrome.recentApps.removeFirst() }
        }
        withAnimation(.easeOut(duration: 0.25)) {
            chrome.launcherVisible = false
            chrome.dockVisible = false // tucks away; point at the bottom edge to bring it back
        }
        if let container { window?.makeFirstResponder(container.screen) }
    }

    private func shell(_ command: String) async -> ShellResult? {
        try? await Shell.run(connection.options.adbPath, ["-s", connection.options.serial, "shell", command], timeout: 20)
    }

    /// Freeform: apps open as resizable windows. Turns on Android's freeform developer
    /// setting (needed on most phones) and switches just this desktop display to it.
    private func applyWindowingMode() async {
        for _ in 0..<30 where connection.virtualDisplayID == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let display = connection.virtualDisplayID else { return }
        if freeform {
            _ = await shell("settings put global enable_freeform_support 1; settings put global force_resizable_activities 1; cmd window set-display-windowing-mode -d \(display) 5")
        } else {
            _ = await shell("cmd window set-display-windowing-mode -d \(display) 1")
        }
    }

    /// Fills the screen. On a flexible desktop the Android display is resized to the
    /// screen's shape, so there are no black bars.
    private func toggleFullScreen() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        if !chrome.isFullScreen {
            savedFrame = window.frame
            chrome.isFullScreen = true
            container?.isFullScreen = true
            NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
            window.setFrame(screen.frame, display: true, animate: true)
            if connection.options.flexDisplay {
                let height = 1080
                let width = Int((CGFloat(height) * screen.frame.width / screen.frame.height / 2).rounded()) * 2
                connection.send(ControlMessage.resizeDisplay(width: width, height: height))
            }
        } else {
            chrome.isFullScreen = false
            container?.isFullScreen = false
            NSApp.presentationOptions = []
            if connection.options.flexDisplay {
                connection.send(ControlMessage.resizeDisplay(width: 1920, height: 1080))
            }
            window.setFrame(savedFrame ?? NSRect(origin: window.frame.origin, size: fittedSize()), display: true, animate: true)
        }
        window.invalidateShadow()
        window.makeFirstResponder(container?.screen)
    }

    private func sendKey(_ code: UInt32) {
        connection.send(ControlMessage.keycode(Android.keyDown, code))
        connection.send(ControlMessage.keycode(Android.keyUp, code))
    }
}

enum MirrorCommand {
    case close, back, home, recents, power, volumeUp, volumeDown, notifications, quickSettings, rotate
    case paste, copy, cut, screenshot, toggleScreen, toggleOnTop, larger, smaller, actualSize, showApps
    case toggleFullScreen, toggleFreeform
}

@MainActor @Observable
final class MirrorChromeModel {
    let title: String
    let canControl: Bool
    var isLoading = true
    var error: String?
    var toolbarVisible = false
    var alwaysOnTop = false
    var screenOff = false
    var isDesktop = false
    var canFullScreen = false
    var isFullScreen = false
    var freeform = false
    var launcherVisible = false
    var dockVisible = false
    var recentApps: [AndroidApp] = []
    @ObservationIgnored var launcher: MirrorLauncherContext?
    @ObservationIgnored var perform: (MirrorCommand) -> Void = { _ in }
    @ObservationIgnored var openApp: (AndroidApp) -> Void = { _ in }

    init(title: String, canControl: Bool) {
        self.title = title
        self.canControl = canControl
    }
}

// MARK: - Window

final class MirrorWindow: NSWindow {
    var onClose: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .miniaturizable], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false // the hover toolbar is the drag handle
        isReleasedWhenClosed = false
        animationBehavior = .documentWindow
        collectionBehavior = [.fullScreenAuxiliary, .managed]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performClose(_ sender: Any?) {
        onClose?()
    }
}

/// The rounded phone-screen shape, plus the hover toolbar and loading/error overlays.
final class MirrorContainerView: NSView {
    let screen = MirrorScreenView()
    var isFullScreen = false {
        didSet {
            layer?.borderWidth = isFullScreen ? 0 : 1
            needsLayout = true
        }
    }
    private let chrome: MirrorChromeModel
    private let toolbarHost: NSHostingView<MirrorToolbar>
    private let overlayHost: NSHostingView<MirrorOverlay>
    private let launcherHost: NSHostingView<MirrorLauncherView>
    private let dockHost: NSHostingView<MirrorDockView>
    private var hideTimer: Timer?

    init(chrome: MirrorChromeModel) {
        self.chrome = chrome
        toolbarHost = NSHostingView(rootView: MirrorToolbar(chrome: chrome))
        overlayHost = NSHostingView(rootView: MirrorOverlay(chrome: chrome))
        launcherHost = NSHostingView(rootView: MirrorLauncherView(chrome: chrome))
        dockHost = NSHostingView(rootView: MirrorDockView(chrome: chrome))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        screen.autoresizingMask = [.width, .height]
        addSubview(screen)
        overlayHost.autoresizingMask = [.width, .height]
        addSubview(overlayHost)
        if chrome.launcher != nil {
            addSubview(launcherHost)
            if chrome.isDesktop { addSubview(dockHost) }
        }
        addSubview(toolbarHost)
        toolbarHost.isHidden = true
        updateOverlayVisibility()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Decides who gets each click. AppKit sends the rest of a click (drags, the release)
    /// to whichever view got the press, so a stray overlay here swallows releases and
    /// leaves a finger stuck down on the phone (which Android turns into a long-press).
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if !toolbarHost.isHidden, chrome.toolbarVisible, toolbarHost.frame.contains(local) {
            return toolbarHost.hitTest(local) ?? toolbarHost
        }
        if chrome.launcherVisible, launcherHost.superview != nil, !launcherHost.isHidden {
            if !dockHost.isHidden, dockHost.superview != nil, dockHost.frame.contains(local) {
                return dockHost.hitTest(local) ?? dockHost
            }
            return launcherHost.hitTest(local) ?? launcherHost
        }
        if chrome.dockVisible, dockHost.superview != nil, !dockHost.isHidden, dockHost.frame.contains(local) {
            return dockHost.hitTest(local) ?? dockHost
        }
        if chrome.error != nil, overlayHost.superview != nil {
            return overlayHost.hitTest(local) ?? overlayHost
        }
        return screen
    }

    private func updateOverlayVisibility() {
        let showOverlay = chrome.isLoading || chrome.error != nil
        if showOverlay, overlayHost.superview == nil {
            overlayHost.frame = bounds
            addSubview(overlayHost, positioned: .below, relativeTo: toolbarHost)
        } else if !showOverlay, overlayHost.superview != nil {
            overlayHost.removeFromSuperview()
        }
        overlayHost.isHidden = !showOverlay
        launcherHost.isHidden = !chrome.launcherVisible
        dockHost.isHidden = !chrome.dockVisible && !chrome.launcherVisible
        needsLayout = true
        withObservationTracking({
            _ = chrome.isLoading; _ = chrome.error; _ = chrome.launcherVisible; _ = chrome.dockVisible; _ = chrome.recentApps
        }, onChange: { [weak self] in
            DispatchQueue.main.async { self?.updateOverlayVisibility() }
        })
    }

    override func layout() {
        super.layout()
        screen.frame = bounds
        overlayHost.frame = bounds
        launcherHost.frame = bounds
        let dockSize = dockHost.fittingSize
        dockHost.frame = NSRect(x: (bounds.width - dockSize.width) / 2, y: 0, width: dockSize.width, height: dockSize.height)
        layer?.cornerRadius = isFullScreen ? 0 : min(bounds.width, bounds.height) * 0.085
        let size = toolbarHost.fittingSize
        toolbarHost.frame = NSRect(x: (bounds.width - size.width) / 2, y: bounds.height - size.height - 10,
                                   width: size.width, height: size.height)
        window?.invalidateShadow()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        setToolbarVisible(point.y > bounds.height - 110 || toolbarHost.frame.insetBy(dx: -20, dy: -20).contains(point))
        // Desktop: the Dock appears when you point at the bottom edge, like on a Mac.
        if chrome.isDesktop, chrome.launcher != nil {
            let wantDock = point.y < 70 || (chrome.dockVisible && dockHost.frame.insetBy(dx: -24, dy: -24).contains(point))
            if wantDock != chrome.dockVisible {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { chrome.dockVisible = wantDock }
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        setToolbarVisible(false)
    }

    private func setToolbarVisible(_ visible: Bool) {
        hideTimer?.invalidate()
        if visible {
            toolbarHost.isHidden = false
            withAnimation(.easeOut(duration: 0.18)) { chrome.toolbarVisible = true }
        } else if chrome.toolbarVisible {
            hideTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    withAnimation(.easeIn(duration: 0.2)) { self.chrome.toolbarVisible = false }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        if !self.chrome.toolbarVisible { self.toolbarHost.isHidden = true }
                    }
                }
            }
        }
    }
}

// MARK: - Screen (video + input)

/// Shows the decoded video and turns mouse, trackpad and keyboard input into Android events.
final class MirrorScreenView: NSView {
    let displayLayer = AVSampleBufferDisplayLayer()
    let translator = TouchTranslator()
    var videoSize: CGSize = .zero {
        didSet {
            guard videoSize != oldValue else { return }
            translator.releaseAll() // pointers belong to the old screen size
            translator.screenSize = videoSize
            updateScale()
        }
    }
    var canControl = true
    var send: ((Data) -> Void)? {
        didSet { translator.send = { [weak self] message in self?.send?(message) } }
    }
    var onCommand: ((MirrorCommand) -> Void)?
    /// Returns true if Escape was used by the window (e.g. to close the app grid).
    var onEscape: (() -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        translator.isButtonPressed = { NSEvent.pressedMouseButtons & 1 != 0 }
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
        updateScale()
    }

    func enqueue(_ sample: CMSampleBuffer, flush: Bool) {
        let renderer = displayLayer.sampleBufferRenderer
        if flush || renderer.status == .failed {
            renderer.flush(removingDisplayedImage: false, completionHandler: nil)
        }
        renderer.enqueue(sample)
    }

    /// Lifts any finger that's still down (window lost focus, closed, rotated…).
    func releaseAllTouches() {
        translator.releaseAll()
    }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Coordinates

    private var videoRect: CGRect {
        guard videoSize.width > 0, videoSize.height > 0 else { return bounds }
        return AVMakeRect(aspectRatio: videoSize, insideRect: bounds)
    }

    private func updateScale() {
        let rect = videoRect
        if rect.width > 0, videoSize.width > 0 { translator.pixelsPerPoint = videoSize.width / rect.width }
    }

    /// The event's position on the phone, in phone pixels.
    private func devicePoint(_ event: NSEvent, clamp: Bool) -> CGPoint? {
        guard videoSize.width > 0 else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let rect = videoRect
        guard clamp || rect.contains(p) else { return nil }
        let x = (p.x - rect.minX) / rect.width * videoSize.width
        let y = (rect.maxY - p.y) / rect.height * videoSize.height
        return CGPoint(x: min(max(x, 0), videoSize.width - 1), y: min(max(y, 0), videoSize.height - 1))
    }

    private static func phase(_ phase: NSEvent.Phase) -> TouchTranslator.Phase? {
        if phase.contains(.ended) { return .ended }
        if phase.contains(.cancelled) { return .cancelled }
        if phase.contains(.began) { return .began }
        if phase.contains(.changed) { return .changed }
        return nil // .mayBegin / .stationary: fingers resting, nothing to do
    }

    // MARK: Mouse & trackpad

    private func logEvent(_ event: NSEvent, _ extra: String = "") {
        let p = convert(event.locationInWindow, from: nil)
        MirrorInputLog.shared.write("\(event.type) click=\(event.clickCount) pressure=\(String(format: "%.2f", event.pressure)) subtype=\(event.subtype.rawValue) buttons=\(NSEvent.pressedMouseButtons) at (\(Int(p.x)), \(Int(p.y))) key=\(window?.isKeyWindow == true) \(extra)")
    }

    override func mouseDown(with event: NSEvent) {
        logEvent(event)
        window?.makeFirstResponder(self)
        guard canControl else { return }
        translator.pointerDown(at: devicePoint(event, clamp: false))
    }

    override func mouseDragged(with event: NSEvent) {
        logEvent(event)
        guard canControl, let point = devicePoint(event, clamp: true) else { return }
        translator.pointerDragged(to: point)
    }

    override func mouseUp(with event: NSEvent) {
        logEvent(event)
        guard canControl, let point = devicePoint(event, clamp: true) else { return }
        translator.pointerUp(at: point)
    }

    override func rightMouseDown(with event: NSEvent) {
        logEvent(event)
        guard canControl else { return }
        translator.releaseAll()
        send?(ControlMessage.backOrScreenOn(Android.keyDown))
    }

    override func rightMouseUp(with event: NSEvent) {
        guard canControl else { return }
        send?(ControlMessage.backOrScreenOn(Android.keyUp))
    }

    override func otherMouseUp(with event: NSEvent) {
        guard canControl else { return }
        onCommand?(.home)
    }

    override func scrollWheel(with event: NSEvent) {
        MirrorInputLog.shared.write("scroll phase=\(event.phase.rawValue) momentum=\(event.momentumPhase.rawValue) precise=\(event.hasPreciseScrollingDeltas) d=(\(String(format: "%.1f", event.scrollingDeltaX)), \(String(format: "%.1f", event.scrollingDeltaY)))")
        guard canControl, videoSize.width > 0 else { return }
        // Android flings by itself when the virtual finger lifts, so the Mac's own
        // momentum events would double it.
        if event.momentumPhase != [] { return }

        if event.hasPreciseScrollingDeltas, event.phase != [] {
            // Trackpad / Magic Mouse: drive a virtual finger that tracks your fingers 1:1.
            guard let phase = Self.phase(event.phase) else { return }
            let scale = translator.pixelsPerPoint
            translator.scroll(phase, delta: CGPoint(x: event.scrollingDeltaX * scale, y: event.scrollingDeltaY * scale),
                              cursor: devicePoint(event, clamp: true) ?? .zero)
            return
        }
        // Classic mouse wheel: real scroll-wheel notches.
        guard let point = devicePoint(event, clamp: true) else { return }
        let dx = -event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        guard dx != 0 || dy != 0 else { return }
        send?(ControlMessage.scroll(x: Int32(point.x), y: Int32(point.y),
                                    width: UInt16(videoSize.width), height: UInt16(videoSize.height),
                                    horizontal: Float(dx), vertical: Float(dy)))
    }

    override func pressureChange(with event: NSEvent) {
        MirrorInputLog.shared.write("pressure stage=\(event.stage) value=\(String(format: "%.2f", event.pressure))")
    }

    override func magnify(with event: NSEvent) {
        MirrorInputLog.shared.write("magnify phase=\(event.phase.rawValue) m=\(String(format: "%.3f", event.magnification))")
        guard canControl, let phase = Self.phase(event.phase), let center = devicePoint(event, clamp: true) else { return }
        translator.magnify(phase, magnification: event.magnification, center: center)
    }

    override func smartMagnify(with event: NSEvent) {
        guard canControl else { return }
        translator.doubleTap(at: devicePoint(event, clamp: false))
    }

    // MARK: Keyboard

    private static let specialKeys: [UInt16: UInt32] = [
        36: Android.enter, 76: Android.enter, 51: Android.del, 117: Android.forwardDel, 48: Android.tab,
        53: Android.back, 123: Android.dpadLeft, 124: Android.dpadRight, 125: Android.dpadDown, 126: Android.dpadUp,
        115: Android.moveHome, 119: Android.moveEnd, 116: Android.pageUp, 121: Android.pageDown,
    ]

    override func keyDown(with event: NSEvent) {
        guard canControl else { return }
        let flags = event.modifierFlags
        var meta: UInt32 = flags.contains(.shift) ? Android.metaShift : 0

        if event.keyCode == 53, onEscape?() == true { return }
        if let code = Self.specialKeys[event.keyCode] {
            // ⌥←/→ moves by word and ⌥⌫ deletes a word, like on the Mac (Ctrl on Android).
            if flags.contains(.option), [123, 124, 51, 117].contains(event.keyCode) { meta |= Android.metaCtrl }
            sendKey(code, meta: meta, repeatCount: event.isARepeat ? 1 : 0)
            return
        }
        if flags.contains(.control),
           let letter = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first,
           letter.value >= 97, letter.value <= 122 {
            sendKey(29 + (letter.value - 97), meta: meta | Android.metaCtrl) // KEYCODE_A…Z
            return
        }
        if let text = event.characters, !text.isEmpty,
           text.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 && !(0xF700...0xF8FF).contains($0.value) }) {
            send?(ControlMessage.text(text))
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let shift: UInt32 = event.modifierFlags.contains(.shift) ? Android.metaShift : 0

        // ⌘ + arrows / delete: Mac text-editing conventions.
        switch event.keyCode {
        case 123: sendKey(Android.moveHome, meta: shift); return true                       // ⌘← line start
        case 124: sendKey(Android.moveEnd, meta: shift); return true                        // ⌘→ line end
        case 126: sendKey(Android.moveHome, meta: shift | Android.metaCtrl); return true    // ⌘↑ top
        case 125: sendKey(Android.moveEnd, meta: shift | Android.metaCtrl); return true     // ⌘↓ bottom
        case 51:                                                                            // ⌘⌫ delete to line start
            sendKey(Android.moveHome, meta: Android.metaShift)
            sendKey(Android.del, meta: 0)
            return true
        default: break
        }

        if event.modifierFlags.contains(.control), event.charactersIgnoringModifiers?.lowercased() == "f" {
            onCommand?(.toggleFullScreen)
            return true
        }
        guard canControl || ["w", "=", "+", "-", "0"].contains(event.charactersIgnoringModifiers ?? ""),
              let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        let command: MirrorCommand?
        switch key {
        case "v": command = .paste
        case "c": command = .copy
        case "x": command = .cut
        case "w": command = .close
        case "1": command = .home
        case "2": command = .recents
        case "3": command = .notifications
        case "[": command = .back
        case "=", "+": command = .larger
        case "-": command = .smaller
        case "0": command = .actualSize
        case "a":
            sendKey(29, meta: Android.metaCtrl) // select all
            return true
        case "z":
            sendKey(54, meta: Android.metaCtrl | shift) // undo, ⇧⌘Z redo
            return true
        default: command = nil
        }
        guard let command else { return super.performKeyEquivalent(with: event) }
        onCommand?(command)
        return true
    }

    private func sendKey(_ code: UInt32, meta: UInt32, repeatCount: UInt32 = 0) {
        send?(ControlMessage.keycode(Android.keyDown, code, repeatCount: repeatCount, meta: meta))
        send?(ControlMessage.keycode(Android.keyUp, code, meta: meta))
    }
}

// MARK: - SwiftUI chrome

struct MirrorToolbar: View {
    let chrome: MirrorChromeModel

    var body: some View {
        HStack(spacing: 2) {
            ChromeButton(symbol: "xmark", help: "Close (⌘W)") { chrome.perform(.close) }
            Divider().frame(height: 16).padding(.horizontal, 3)
            if chrome.canControl {
                ChromeButton(symbol: "chevron.backward", help: "Back (Esc or right-click)") { chrome.perform(.back) }
                ChromeButton(symbol: "circle", help: "Home (⌘1)") { chrome.perform(.home) }
                ChromeButton(symbol: "square.on.square", help: "Recent Apps (⌘2)") { chrome.perform(.recents) }
                if chrome.launcher != nil {
                    ChromeButton(symbol: "square.grid.3x3.fill", help: "Open an App") { chrome.perform(.showApps) }
                }
            }
            if chrome.canFullScreen {
                ChromeButton(symbol: chrome.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             help: chrome.isFullScreen ? "Exit Full Screen (⌃⌘F)" : "Full Screen (⌃⌘F)") { chrome.perform(.toggleFullScreen) }
            }
            Menu {
                if chrome.canControl {
                    Button("Notifications") { chrome.perform(.notifications) }
                    Button("Quick Settings") { chrome.perform(.quickSettings) }
                    Divider()
                    Button("Volume Up") { chrome.perform(.volumeUp) }
                    Button("Volume Down") { chrome.perform(.volumeDown) }
                    Button("Rotate Phone") { chrome.perform(.rotate) }
                    Button("Lock or Wake") { chrome.perform(.power) }
                    Toggle("Phone Screen Off", isOn: Binding(get: { chrome.screenOff }, set: { _ in chrome.perform(.toggleScreen) }))
                    Divider()
                }
                if chrome.isDesktop {
                    Toggle("Freeform Windows", isOn: Binding(get: { chrome.freeform }, set: { _ in chrome.perform(.toggleFreeform) }))
                    Divider()
                }
                Button("Take Screenshot") { chrome.perform(.screenshot) }
                Toggle("Keep on Top", isOn: Binding(get: { chrome.alwaysOnTop }, set: { _ in chrome.perform(.toggleOnTop) }))
                Divider()
                Button("Larger (⌘+)") { chrome.perform(.larger) }
                Button("Smaller (⌘−)") { chrome.perform(.smaller) }
                Button("Default Size (⌘0)") { chrome.perform(.actualSize) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(WindowDragArea())
        .glassBackground(in: Capsule())
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .opacity(chrome.toolbarVisible ? 1 : 0)
        .offset(y: chrome.toolbarVisible ? 0 : -6)
        .padding(14)
    }
}

struct ChromeButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.16 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

struct MirrorOverlay: View {
    let chrome: MirrorChromeModel

    var body: some View {
        ZStack {
            Color.black.opacity(chrome.error == nil ? 1 : 0.75)
            VStack(spacing: 14) {
                if let error = chrome.error {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 24)
                    Button("Close") { chrome.perform(.close) }
                        .glassStyle()
                        .environment(\.colorScheme, .dark)
                } else {
                    Image(systemName: "smartphone")
                        .font(.system(size: 40, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.85))
                        .symbolEffect(.pulse, options: .repeating)
                    Text("Connecting to \(chrome.title)…")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }
}

/// Dragging here moves the borderless window, like a title bar.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
