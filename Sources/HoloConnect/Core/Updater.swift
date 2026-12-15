import AppKit
import CryptoKit
import Foundation
import Observation

/// Keeps holo.connect up to date from its GitHub releases.
///
/// Checks the repository's latest release (at launch and every few hours, or when asked), offers
/// it, and on the user's go-ahead downloads the DMG, verifies it against the release's SHA-256
/// checksum, checks that it holds holo.connect at the offered version, and swaps it in for the
/// running app (a small script does the swap once the app has quit, then opens the new version).
@MainActor @Observable
final class Updater {
    static let repository = "MyHoloLove/holo-connect"
    private static let checkInterval: TimeInterval = 6 * 60 * 60

    struct Release: Equatable, Sendable {
        let version: String
        let notes: String
        let page: URL
        let dmg: URL
        let dmgName: String
        let dmgSize: Int64
        let checksum: URL?
        let published: Date?
    }

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(received: Int64, total: Int64)
        case installing
        case relaunching
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// The release the update window is about (kept while it downloads and installs).
    private(set) var offered: Release?
    private(set) var lastChecked: Date? = UserDefaults.standard.object(forKey: "updates.lastChecked") as? Date

    var automaticallyChecks: Bool = UserDefaults.standard.object(forKey: "updates.automatic") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automaticallyChecks, forKey: "updates.automatic")
            schedule()
        }
    }

    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// Local builds are versioned "1.0"; GitHub releases "1.0.<build>". Development builds don't
    /// check on their own, so a build being worked on isn't replaced by a release.
    var isDevelopmentBuild: Bool { Self.isDevelopmentBuild }
    static var isDevelopmentBuild: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0").split(separator: ".").count < 3
    }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let window = UpdateWindowController()
    @ObservationIgnored private var skippedVersion: String? {
        get { UserDefaults.standard.string(forKey: "updates.skipped") }
        set { UserDefaults.standard.set(newValue, forKey: "updates.skipped") }
    }

    // MARK: Checking

    func start() {
        schedule()
        // Diagnostics, for testing updates on a copy: `-updateSelfTest prompt` shows the offer,
        // `-updateSelfTest install` installs without asking.
        switch UserDefaults.standard.string(forKey: "updateSelfTest") {
        case "prompt":
            Task {
                try? await Task.sleep(for: .seconds(2))
                checkNow()
            }
        case "install":
            Task {
                try? await Task.sleep(for: .seconds(2))
                if let release = await check(userInitiated: true) { install(release) }
            }
        default:
            break
        }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard automaticallyChecks, !isDevelopmentBuild else { return }
        let due = (lastChecked?.addingTimeInterval(Self.checkInterval) ?? .distantPast).timeIntervalSinceNow
        // Shortly after launch at the earliest, so starting up stays quick.
        timer = Timer.scheduledTimer(withTimeInterval: max(due, 10), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task {
                    _ = await self.check(userInitiated: false)
                    self.schedule()
                }
            }
        }
    }

    /// Check for Updates… (menu, settings): always shows the outcome.
    func checkNow() {
        window.show(self)
        Task { _ = await check(userInitiated: true) }
    }

    /// Looks for a newer release. Automatic checks stay quiet unless there's one to offer
    /// (and it wasn't skipped); a check the user asked for always reports.
    @discardableResult
    private func check(userInitiated: Bool) async -> Release? {
        switch phase {
        case .checking, .downloading, .installing, .relaunching: return nil
        default: break
        }
        phase = .checking
        do {
            var release = try await Self.latestRelease()
            // Diagnostics: sample notes for the update window in a self-test.
            if UserDefaults.standard.string(forKey: "updateSelfTest") != nil,
               let notes = UserDefaults.standard.string(forKey: "updateSelfTestNotes") {
                release = Release(version: release.version, notes: notes, page: release.page, dmg: release.dmg,
                                  dmgName: release.dmgName, dmgSize: release.dmgSize, checksum: release.checksum,
                                  published: release.published)
            }
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked, forKey: "updates.lastChecked")
            guard Self.isVersion(release.version, newerThan: currentVersion) else {
                phase = userInitiated ? .upToDate : .idle
                return nil
            }
            if !userInitiated, release.version == skippedVersion {
                phase = .idle
                return nil
            }
            offered = release
            phase = .available(release)
            window.show(self)
            return release
        } catch {
            phase = userInitiated ? .failed("Couldn’t check for updates. \(error.localizedDescription)") : .idle
            return nil
        }
    }

    // MARK: Choices

    func skip(_ release: Release) {
        skippedVersion = release.version
        dismiss()
    }

    func remindLater() { dismiss() }

    func dismiss() {
        work?.cancel()
        work = nil
        switch phase {
        case .installing, .relaunching: return
        default: break
        }
        phase = .idle
        offered = nil
        window.close()
    }

    func openReleasePage() {
        let page = offered?.page ?? URL(string: "https://github.com/\(Self.repository)/releases/latest")!
        NSWorkspace.shared.open(page)
    }

    // MARK: Installing

    func install(_ release: Release) {
        offered = release
        phase = .downloading(received: 0, total: release.dmgSize)
        work = Task {
            do {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holo.connect-update-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let dmg = folder.appendingPathComponent(release.dmgName)
                let updater = self
                try await UpdateDownload(destination: dmg) { [weak updater] received, total in
                    Task { @MainActor in
                        guard let self = updater, case .downloading = self.phase else { return }
                        self.phase = .downloading(received: received, total: total > 0 ? total : release.dmgSize)
                    }
                }.run(release.dmg)
                try Task.checkCancellation()
                phase = .installing
                try await Self.verifyChecksum(of: dmg, against: release.checksum)

                let target = Bundle.main.bundleURL
                guard Self.canReplace(target) else {
                    // Somewhere holo.connect can't write (a read-only volume, or a folder owned by
                    // another user): leave the last step to the user.
                    NSWorkspace.shared.open(dmg)
                    phase = .failed("holo.connect can’t replace itself where it is. The new version is open in Finder: drag holo.connect to Applications.")
                    return
                }
                let staged = try await Self.stage(dmg: dmg, version: release.version, next: target)
                try Self.launchSwap(staged: staged, target: target, folder: folder)
                phase = .relaunching
                HandsFreeLog.write("update: installing \(release.version), relaunching")
                try? await Task.sleep(for: .milliseconds(600))
                NSApp.terminate(nil)
            } catch is CancellationError {
                phase = .available(release)
            } catch {
                phase = .failed(error.localizedDescription)
                HandsFreeLog.write("update: failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - GitHub

    private struct APIRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int64
            let browser_download_url: URL
        }

        let tag_name: String
        let body: String?
        let html_url: URL
        let published_at: Date?
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    private static func latestRelease() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("holo.connect", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError("GitHub answered \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let api = try decoder.decode(APIRelease.self, from: data)
        guard let dmg = api.assets.first(where: { $0.name.hasSuffix(".dmg") }) else {
            throw UpdateError("The latest release has no disk image.")
        }
        let checksum = api.assets.first { $0.name == dmg.name + ".sha256" }
        let version = api.tag_name.hasPrefix("v") ? String(api.tag_name.dropFirst()) : api.tag_name
        return Release(version: version, notes: api.body ?? "", page: api.html_url, dmg: dmg.browser_download_url,
                       dmgName: dmg.name, dmgSize: dmg.size, checksum: checksum?.browser_download_url,
                       published: api.published_at)
    }

    /// Compares dotted versions numerically ("1.0.10" is newer than "1.0.9").
    nonisolated static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    // MARK: - Verifying and staging

    private static func verifyChecksum(of file: URL, against checksumURL: URL?) async throws {
        guard let checksumURL else { throw UpdateError("The release has no checksum, so the download can’t be verified.") }
        var request = URLRequest(url: checksumURL)
        request.setValue("holo.connect", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let expected = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace).first?.lowercased(),
              expected.count == 64 else {
            throw UpdateError("The release’s checksum couldn’t be read.")
        }
        let actual = try await Task.detached { try sha256(of: file) }.value
        guard actual == expected else { throw UpdateError("The download didn’t match the release’s checksum, so it wasn’t installed.") }
    }

    nonisolated private static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func canReplace(_ app: URL) -> Bool {
        let fm = FileManager.default
        let parent = app.deletingLastPathComponent().path
        // App Translocation runs downloaded apps from a read-only random path.
        return !app.path.contains("/AppTranslocation/") && fm.isWritableFile(atPath: parent) && fm.isWritableFile(atPath: app.path)
    }

    /// Mounts the DMG, checks its app, and copies it next to the running app (same volume, so the
    /// final swap is two renames).
    private static func stage(dmg: URL, version: String, next target: URL) async throws -> URL {
        let mount = dmg.deletingLastPathComponent().appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let attach = try await Shell.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen",
                                                              "-mountpoint", mount.path, dmg.path], timeout: 120)
        guard attach.ok else { throw UpdateError("The update’s disk image couldn’t be opened. \(attach.message)") }
        defer { Task.detached { _ = try? await Shell.run("/usr/bin/hdiutil", ["detach", "-force", mount.path], timeout: 60) } }

        let contents = (try? FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)) ?? []
        guard let app = contents.first(where: { $0.pathExtension == "app" }),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else {
            throw UpdateError("The update’s disk image doesn’t contain holo.connect.")
        }
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
            throw UpdateError("The update’s disk image holds a different app, so it wasn’t installed.")
        }
        guard info["CFBundleShortVersionString"] as? String == version else {
            throw UpdateError("The update’s disk image holds a different version than the release, so it wasn’t installed.")
        }

        let staged = target.deletingLastPathComponent().appendingPathComponent(".holo.connect-\(version)-update.app")
        try? FileManager.default.removeItem(at: staged)
        let copy = try await Shell.run("/usr/bin/ditto", [app.path, staged.path], timeout: 120)
        guard copy.ok else { throw UpdateError("The update couldn’t be copied into place. \(copy.message)") }
        let verify = try await Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path], timeout: 60)
        guard verify.ok else {
            try? FileManager.default.removeItem(at: staged)
            throw UpdateError("The update’s code signature didn’t check out, so it wasn’t installed.")
        }
        // Downloaded by holo.connect itself, so it isn't quarantined; make sure, or Gatekeeper
        // would stop the new version from opening.
        _ = try? await Shell.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path], timeout: 30)
        return staged
    }

    /// Starts the script that swaps the staged app in once this one quits, then opens it.
    private static func launchSwap(staged: URL, target: URL, folder: URL) throws {
        let script = folder.appendingPathComponent("install.sh")
        try """
        #!/bin/sh
        # holo.connect updater: replaces the app once it has quit, then opens the new version.
        pid="$1"; target="$2"; staged="$3"; folder="$4"; shift 4
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 600 ]; do sleep 0.1; i=$((i+1)); done
        old="${target%.app}.old-$$.app"
        if mv "$target" "$old" && mv "$staged" "$target"; then
          rm -rf "$old"
        else
          [ -d "$old" ] && [ ! -e "$target" ] && mv "$old" "$target"
          rm -rf "$staged"
        fi
        if [ "$#" -gt 0 ]; then open "$target" --args "$@"; else open "$target"; fi
        rm -rf "$folder"
        """.write(to: script, atomically: true, encoding: .utf8)

        // A copy launched in demo mode (testing) comes back in demo mode.
        let relaunchArgs = Demo.isOn ? ["-demo", "YES"] : []
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), target.path,
                             staged.path, folder.path] + relaunchArgs
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// MARK: - Download with progress

private final class UpdateDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let progress: @Sendable (Int64, Int64) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var moveError: Error?

    init(destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func run(_ url: URL) async throws {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("holo.connect", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            moveError = UpdateError("The download failed (GitHub answered \(http.statusCode)).")
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : error)
        } else if let moveError {
            continuation?.resume(throwing: moveError)
        } else {
            continuation?.resume()
        }
        continuation = nil
    }
}
