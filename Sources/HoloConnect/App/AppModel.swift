import AppKit
import Observation
import SwiftUI

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let symbol: String
    let message: String
    var revealURL: URL?
    var isError = false
}

enum Preferences {
    /// Diagnostics, for pictures of a real phone: `-hidePersonal YES` masks names, numbers and
    /// messages, and leaves the person's own files out of Files.
    static var hidesPersonal: Bool { UserDefaults.standard.bool(forKey: "hidePersonal") }

    static var downloadFolder: URL {
        if let path = UserDefaults.standard.string(forKey: "downloadFolder"), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
    }

    static var screenshotFolder: URL {
        if let path = UserDefaults.standard.string(forKey: "screenshotFolder"), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first!
    }

    static func chooseFolder(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// The app's root state: owns every manager and the shared user actions.
@MainActor @Observable
final class AppModel {
    let toolchain = Toolchain()
    let devices = DeviceManager()
    let keeper = ConnectionKeeper()
    let transfers = TransferManager()
    let mirror = MirrorManager()
    let pairing = WirelessPairing()
    let files = FileBrowser()
    let photos = PhotoLibrary()
    let apps = AppLibrary()
    @ObservationIgnored let thumbnails = ThumbnailLoader()
    @ObservationIgnored let appIcons = AppIconLoader()
    let continuity = ContinuityCenter()
    let updater = Updater()
    let insights = InsightsCenter()

    var sidebar: SidebarItem? = .overview
    var toast: Toast?
    var previewURL: URL?
    /// The phone's screen from the last live preview (Overview).
    private(set) var phoneScreen: NSImage?
    /// The phone's screen is off.
    private(set) var phoneIsAsleep = false

    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var started = false

    var adb: ADB? { toolchain.adb }
    var device: Device? { devices.selected }

    func start() {
        guard !started else { return }
        started = true
        updater.start()
        toolchain.onChange = { [weak self] in self?.applyToolPaths() }
        devices.onConnect = { [weak self] device in
            self?.showToast("checkmark.circle.fill", "\(device.name) connected")
        }
        devices.onDisconnect = { [weak self] device in
            self?.showToast("bolt.horizontal.circle", "\(device.name) disconnected")
            self?.phoneScreen = nil
            self?.phoneIsAsleep = false
        }
        devices.onUSBBlocked = { [weak self] in
            self?.showToast("cable.connector.slash", "Your Mac is blocking the cable. Plug it in again and click Allow", isError: true)
        }
        mirror.onScreenshot = { [weak self] in self?.takeScreenshot() }
        continuity.appName = { [weak self] package in
            self?.apps.apps.first { $0.package == package }?.name ?? AppNaming.name(for: package)
        }
        continuity.appIconImage = { [weak self] package in self?.appIcons.cached(package)?.image }
        continuity.openApp = { [weak self] package in self?.openPhoneApp(package) }
        devices.onChange = { [weak self] in
            self?.keeper.devicesChanged()
            self?.updateContinuity()
        }
        devices.remembered = { [weak self] id in self?.keeper.phones.first { $0.id == id }?.info }
        devices.isBusy = { [weak self] in self.map { !$0.mirror.sessions.isEmpty || $0.transfers.hasActive } ?? false }
        NotificationCenter.default.addObserver(forName: .holoSendFiles, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let urls = note.object as? [URL] else { return }
                self?.sendFilesToPhone(urls)
            }
        }
        mirror.makeLauncherContext = { [weak self] device in
            guard let self, let adb = self.adb else { return nil }
            self.apps.load(device, adb: adb) // no-op if already loaded for this phone
            return MirrorLauncherContext(library: self.apps, icons: self.appIcons, serial: device.serial)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mirror.stopAll() }
        }
        toolchain.refresh()
        // Pick up tools installed outside holo.connect (e.g. from Terminal) when the user comes back.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.toolchain.isInstalling,
                      !self.toolchain.hasADB || !self.toolchain.hasScrcpy else { return }
                self.toolchain.refresh()
            }
        }
        // `--args -autoMirror YES` starts mirroring the first phone as soon as it's ready.
        if UserDefaults.standard.bool(forKey: "autoMirror") {
            Task {
                for _ in 0..<60 {
                    if let device, mirror.scrcpyVersion != nil {
                        let kind: MirrorKind = UserDefaults.standard.string(forKey: "autoMirrorKind") == "desktop" ? .desktop : .screen
                        mirror.start(kind, on: device)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
        // `--args -startSection files` opens straight to a section (handy for demos).
        switch UserDefaults.standard.string(forKey: "startSection") {
        case "mirroring": select(.mirroring)
        case "apps": select(.apps)
        case "photos": select(.photos)
        case "files": select(.location(.downloads))
        case "storage": select(.location(.internalStorage))
        case "wireless": select(.wireless)
        case "messages": select(.messages)
        case "calls": select(.calls)
        case "notifications": select(.notifications)
        default: break
        }
    }

    func refreshTools() {
        toolchain.refresh()
    }

    private func applyToolPaths() {
        transfers.adbPath = toolchain.adbPath
        mirror.scrcpyPath = toolchain.scrcpyPath
        mirror.scrcpyVersion = toolchain.scrcpyVersion
        devices.start(adb: toolchain.adb)
        keeper.start(adb: toolchain.adb, devices: devices)
        updateContinuity()
    }

    /// Points clipboard sync, notifications, calls and messages at the selected phone.
    func updateContinuity() {
        let server = toolchain.scrcpyPath.flatMap(MirrorManager.serverPath(for:))
        continuity.attach(device: device, adb: adb, serverPath: server, version: toolchain.scrcpyVersion)
    }

    /// Opens a phone app in its own Mac window when possible, otherwise on the phone.
    func openPhoneApp(_ package: String) {
        guard let device else { return }
        let app = apps.apps.first { $0.package == package } ?? AndroidApp(package: package, isSystem: false)
        if toolchain.supportsVirtualDisplays, device.info.sdk >= 29 {
            mirror.start(.app(package: package, name: app.name), on: device)
        } else {
            launch(app)
        }
    }

    /// Copies files to the phone's Downloads folder (Dock icon drops, "Send Files…").
    func sendFilesToPhone(_ urls: [URL]? = nil) {
        guard device != nil else {
            showToast("exclamationmark.triangle.fill", "Connect your phone to send files", isError: true)
            return
        }
        var files = urls ?? []
        if urls == nil {
            let panel = NSOpenPanel()
            panel.title = "Send to \(device?.name ?? "Phone")"
            panel.prompt = "Send"
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = true
            guard panel.runModal() == .OK else { return }
            files = panel.urls
        }
        guard !files.isEmpty else { return }
        upload(files, to: "/sdcard/Download")
    }

    /// Sidebar navigation; picking a storage location also jumps the file browser there.
    func select(_ item: SidebarItem?) {
        sidebar = item
        if case .location(let location) = item {
            files.open(location.path)
        }
    }

    func showInFiles(_ remoteFolder: String) {
        sidebar = .location(.internalStorage)
        files.open(remoteFolder)
    }

    // MARK: Toasts

    func showToast(_ symbol: String, _ message: String, reveal: URL? = nil, isError: Bool = false) {
        toast = Toast(symbol: symbol, message: message, revealURL: reveal, isError: isError)
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(reveal == nil ? 2.6 : 4.5))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    func showError(_ error: Error) {
        showToast("exclamationmark.triangle.fill", error.localizedDescription, isError: true)
    }

    // MARK: Phone actions

    /// Refreshes the live picture of the phone's screen.
    func refreshPhoneScreen() async {
        if Demo.isOn { phoneScreen = Demo.screen; return }
        guard let device, let adb, let data = try? await adb.screenshot(device.serial) else { return }
        let result = await Task.detached(priority: .utility) { () -> (image: CGImage, isBlack: Bool)? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
            return (image, Self.isBlack(image))
        }.value
        guard let result, self.device?.id == device.id else { return }
        withAnimation(.easeInOut(duration: 0.4)) {
            phoneScreen = NSImage(cgImage: result.image, size: NSSize(width: result.image.width, height: result.image.height))
            if phoneIsAsleep != result.isBlack { phoneIsAsleep = result.isBlack }
        }
    }

    /// A picture with nothing lit in it is a screen that's off.
    private nonisolated static func isBlack(_ image: CGImage) -> Bool {
        let width = 36, height = 80
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn && (pixels.max() ?? 255) < 10
    }

    func takeScreenshot() {
        guard let device, let adb else { return }
        Task {
            do {
                let data = try await adb.screenshot(device.serial)
                let stamp = Date().formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)) + " at " +
                    Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)).replacingOccurrences(of: ":", with: ".")
                let folder = Preferences.screenshotFolder
                let url = TransferManager.uniqueURL(in: folder, name: "Android Screenshot \(stamp.replacingOccurrences(of: "/", with: "-")).png")
                try data.write(to: url)
                NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif", byReference: true)?.play()
                showToast("camera.viewfinder", "Screenshot saved to \(folder.lastPathComponent)", reveal: url)
            } catch {
                showError(error)
            }
        }
    }

    func sendKey(_ code: Int) {
        guard let device, let adb else { return }
        Task { await adb.keyEvent(device.serial, code) }
    }

    func openOnPhone(_ link: String) {
        guard let device, let adb else { return }
        var link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        if !link.contains("://") { link = "https://" + link }
        Task {
            do {
                try await adb.openURL(device.serial, link)
                showToast("arrow.up.right.square", "Opened on \(device.name)")
            } catch {
                showError(error)
            }
        }
    }

    // MARK: Files

    func download(_ items: [RemoteFile], to folder: URL? = nil) {
        guard let device, !items.isEmpty else { return }
        let destination = folder ?? Preferences.downloadFolder
        let total = items.count
        var finished = 0
        var lastURL: URL?
        for item in items {
            transfers.download(item, serial: device.serial, to: destination) { [weak self] transfer in
                guard let self else { return }
                finished += 1
                if transfer.state == .finished { lastURL = transfer.destination }
                if case .failed(let message) = transfer.state {
                    self.showToast("exclamationmark.triangle.fill", message, isError: true)
                } else if finished == total, let lastURL {
                    let label = total == 1 ? lastURL.lastPathComponent : "\(total) items"
                    self.showToast("checkmark.circle.fill", "Saved \(label) to \(destination.lastPathComponent)", reveal: lastURL)
                }
            }
        }
    }

    func upload(_ urls: [URL], to remoteFolder: String) {
        guard let device, let adb, !urls.isEmpty else { return }
        let total = urls.count
        var finished = 0
        for url in urls {
            transfers.upload(url, serial: device.serial, to: remoteFolder) { [weak self] transfer in
                guard let self else { return }
                finished += 1
                if transfer.state == .finished {
                    let remotePath = (remoteFolder.hasSuffix("/") ? remoteFolder : remoteFolder + "/") + url.lastPathComponent
                    Task { await adb.scanMedia(device.serial, path: remotePath) }
                } else if case .failed(let message) = transfer.state {
                    self.showToast("exclamationmark.triangle.fill", message, isError: true)
                }
                if self.files.path == remoteFolder || self.files.path + "/" == remoteFolder { self.files.reload() }
                if finished == total, transfer.state == .finished {
                    self.showToast("checkmark.circle.fill", total == 1 ? "Copied \(url.lastPathComponent) to \(device.name)" : "Copied \(total) items to \(device.name)")
                }
            }
        }
    }

    func install(_ apks: [URL]) {
        guard let device else { return }
        for apk in apks {
            transfers.install(apk, serial: device.serial) { [weak self] transfer in
                guard let self else { return }
                if transfer.state == .finished {
                    self.showToast("checkmark.circle.fill", "Installed \(apk.deletingPathExtension().lastPathComponent)")
                    if let adb = self.adb { self.apps.load(device, adb: adb, force: true) }
                } else if case .failed(let message) = transfer.state {
                    self.showToast("exclamationmark.triangle.fill", message, isError: true)
                }
            }
        }
    }

    /// Copies a file to a cache folder and opens it in Quick Look.
    func quickLook(_ file: RemoteFile) {
        guard let device, !file.isDirectory else { return }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let folder = caches.appendingPathComponent("holo.connect/Preview/\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        transfers.download(file, serial: device.serial, to: folder, uniqueName: false) { [weak self] transfer in
            guard let self else { return }
            if transfer.state == .finished, let url = transfer.destination {
                self.previewURL = url
            } else if case .failed(let message) = transfer.state {
                self.showToast("exclamationmark.triangle.fill", message, isError: true)
            }
        }
    }

    func delete(_ items: [RemoteFile]) {
        guard let device, let adb, !items.isEmpty else { return }
        Task {
            do {
                try await adb.delete(device.serial, paths: items.map(\.path))
                showToast("trash", items.count == 1 ? "Deleted \(items[0].name)" : "Deleted \(items.count) items")
            } catch {
                showError(error)
            }
            files.reload()
        }
    }

    func rename(_ item: RemoteFile, to newName: String) {
        guard let device, let adb else { return }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.name, !name.contains("/") else { return }
        let target = ((item.path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)
        Task {
            do { try await adb.move(device.serial, from: item.path, to: target) } catch { showError(error) }
            files.reload()
        }
    }

    func newFolder(named name: String, in folder: String) {
        guard let device, let adb else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else { return }
        Task {
            do { try await adb.makeDirectory(device.serial, path: (folder as NSString).appendingPathComponent(name)) } catch { showError(error) }
            files.reload()
        }
    }

    // MARK: Apps

    func launch(_ app: AndroidApp) {
        guard let device, let adb else { return }
        Task {
            do {
                try await adb.launchApp(device.serial, package: app.package)
                showToast("smartphone", "Opened \(app.name) on \(device.name)")
            } catch { showError(error) }
        }
    }

    func uninstall(_ app: AndroidApp) {
        guard let device, let adb else { return }
        Task {
            do {
                try await adb.uninstall(device.serial, package: app.package)
                apps.remove(app.package)
                showToast("trash", "Uninstalled \(app.name)")
            } catch { showError(error) }
        }
    }
}
