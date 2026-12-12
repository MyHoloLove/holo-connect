import Foundation
import Observation

/// Finds (and can install) the command-line tools holo.connect is built on:
/// `adb` from Android Platform Tools, and `scrcpy` for mirroring.
@MainActor @Observable
final class Toolchain {
    private(set) var adbPath: String?
    private(set) var scrcpyPath: String?
    private(set) var brewPath: String?
    private(set) var adbVersion: String?
    private(set) var scrcpyVersion: String?

    private(set) var isInstalling = false
    private(set) var installLog = ""
    private(set) var installError: String?

    var hasADB: Bool { adbPath != nil }
    var hasScrcpy: Bool { scrcpyPath != nil }
    var adb: ADB? { adbPath.map(ADB.init(path:)) }

    var scrcpyMajor: Int {
        Int(scrcpyVersion?.split(separator: ".").first ?? "") ?? 0
    }

    /// Virtual displays (app windows, desktop mode) arrived in scrcpy 3.0.
    var supportsVirtualDisplays: Bool { scrcpyMajor >= 3 }

    /// Called whenever tool paths may have changed.
    var onChange: (() -> Void)?

    func refresh() {
        let defaults = UserDefaults.standard
        adbPath = Self.locate("adb", override: defaults.string(forKey: "adbPathOverride"))
        scrcpyPath = Self.locate("scrcpy", override: defaults.string(forKey: "scrcpyPathOverride"))
        brewPath = Self.locate("brew", override: nil)
        if Demo.isOn {
            adbPath = adbPath ?? "/usr/bin/true"
            scrcpyPath = scrcpyPath ?? "/usr/bin/true"
        }
        ToolPaths.adb = adbPath
        ToolPaths.scrcpy = scrcpyPath
        onChange?()
        Task { await loadVersions() }
    }

    static func locate(_ name: String, override: String?) -> String? {
        let fm = FileManager.default
        if let override, !override.isEmpty, fm.isExecutableFile(atPath: override) { return override }
        for dir in Shell.searchPaths {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    private func loadVersions() async {
        // In demo mode, stand-ins for missing tools report plausible versions.
        if Demo.isOn, scrcpyPath == "/usr/bin/true" {
            scrcpyVersion = "3.3"
        } else if let scrcpyPath, let r = try? await Shell.run(scrcpyPath, ["--version"], timeout: 10) {
            scrcpyVersion = (r.out + r.err).firstMatch(#"scrcpy\s+v?(\d+(?:\.\d+)*)"#)?.first
        } else {
            scrcpyVersion = nil
        }
        if Demo.isOn, adbPath == "/usr/bin/true" {
            adbVersion = "37.0.3"
        } else if let adbPath, let r = try? await Shell.run(adbPath, ["version"], timeout: 10) {
            adbVersion = r.out.firstMatch(#"Version\s+([\w.\-]+)"#)?.first
        } else {
            adbVersion = nil
        }
        onChange?()
    }

    /// Installs whatever is missing using Homebrew.
    func installMissing() {
        guard let brew = brewPath, !isInstalling else { return }
        var steps: [String] = []
        if adbPath == nil { steps.append("'\(brew)' install --cask android-platform-tools") }
        if scrcpyPath == nil { steps.append("'\(brew)' install scrcpy") }
        guard !steps.isEmpty else { return }

        isInstalling = true
        installError = nil
        installLog = ""
        let process = StreamingProcess(executable: "/bin/zsh", arguments: ["-c", steps.joined(separator: " && ")])
        do {
            try process.start(onOutput: { chunk in
                Task { @MainActor in
                    self.installLog += chunk
                    if self.installLog.count > 20_000 { self.installLog = String(self.installLog.suffix(20_000)) }
                }
            }, onExit: { status, output in
                Task { @MainActor in
                    self.isInstalling = false
                    if status != 0 {
                        let lastLine = output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
                        self.installError = "Homebrew couldn’t finish installing. \(lastLine)"
                    }
                    self.refresh()
                }
            })
        } catch {
            isInstalling = false
            installError = error.localizedDescription
        }
    }
}
