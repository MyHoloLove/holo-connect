import Foundation

struct MDNSService: Identifiable, Hashable, Sendable {
    let name: String
    let type: String
    let address: String
    var id: String { name + type }
    var isPairing: Bool { type.contains("_adb-tls-pairing") }
    var isConnect: Bool { type.contains("_adb-tls-connect") }
    var host: String { address.split(separator: ":").first.map(String.init) ?? address }
}

enum Scrcpy {
    /// Real app names ("WhatsApp", not "com.whatsapp"), via `scrcpy --list-apps`.
    static func appLabels(scrcpy: String, serial: String) async -> [String: String] {
        guard let result = try? await Shell.run(scrcpy, ["--serial=\(serial)", "--list-apps"], timeout: 30) else { return [:] }
        var labels: [String: String] = [:]
        for raw in (result.out + "\n" + result.err).split(whereSeparator: \.isNewline) {
            // " * Settings            com.android.settings"  (* = system, - = user)
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("* ") || line.hasPrefix("- ") else { continue }
            let body = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard let split = body.lastIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let package = String(body[body.index(after: split)...])
            let label = body[..<split].trimmingCharacters(in: .whitespaces)
            guard package.contains("."), !label.isEmpty else { continue }
            labels[package] = label
        }
        return labels
    }
}

/// A thin, typed wrapper around the `adb` command-line tool.
struct ADB: Sendable {
    let path: String

    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func run(_ args: [String], timeout: TimeInterval? = 45) async throws -> ShellResult {
        try await Shell.run(path, args, timeout: timeout)
    }

    /// Runs a command in the device's shell and returns stdout, throwing on failure.
    @discardableResult
    func shell(_ serial: String, _ command: String, timeout: TimeInterval? = 45) async throws -> String {
        let r = try await run(["-s", serial, "shell", command], timeout: timeout)
        if !r.ok { throw ShellError.failed(r.message.isEmpty ? "The command failed on your phone." : r.message) }
        return r.out
    }

    func startServer() async {
        _ = try? await run(["start-server"], timeout: 20)
    }

    func restartServer() async {
        _ = try? await run(["kill-server"], timeout: 10)
        await startServer()
    }

    // MARK: Devices

    func listDevices() async throws -> [DeviceListing] {
        let r = try await run(["devices", "-l"], timeout: 6)
        return DeviceListing.parse(r.out)
    }

    func hardwareSerial(_ serial: String) async -> String? {
        let out = try? await shell(serial, "getprop ro.serialno", timeout: 5)
        let value = out?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    func deviceInfo(_ serial: String) async throws -> DeviceInfo {
        let command = [
            "getprop",
            "echo '@@RELAY_BATTERY'", "dumpsys battery",
            "echo '@@RELAY_DF'", "(df -k /sdcard/ 2>/dev/null || df -k /data)",
            "echo '@@RELAY_WM'", "wm size",
            "echo '@@RELAY_NAME'", "settings get global device_name",
            "echo '@@RELAY_IP'", "ip -f inet addr show wlan0 2>/dev/null",
        ].joined(separator: "; ")
        let r = try await run(["-s", serial, "shell", command], timeout: 20)
        guard !r.out.isEmpty else { throw ShellError.failed(r.message) }
        return DeviceInfo.parse(r.out)
    }

    func screenshot(_ serial: String) async throws -> Data {
        let r = try await run(["-s", serial, "exec-out", "screencap", "-p"], timeout: 20)
        guard r.ok, r.stdout.count > 64 else { throw ShellError.failed("Couldn’t capture your phone’s screen.") }
        return r.stdout
    }

    func keyEvent(_ serial: String, _ code: Int) async {
        _ = try? await shell(serial, "input keyevent \(code)", timeout: 10)
    }

    func openURL(_ serial: String, _ url: String) async throws {
        try await shell(serial, "am start -a android.intent.action.VIEW -d \(ADB.quote(url))", timeout: 15)
    }

    // MARK: Files

    func list(_ serial: String, path: String) async throws -> [RemoteFile] {
        let dir = path.hasSuffix("/") ? path : path + "/"
        let r = try await run(["-s", serial, "shell", "ls -la \(ADB.quote(dir))"], timeout: 30)
        let files = RemoteFile.parseListing(r.out, in: path)
        if files.isEmpty && !r.ok {
            let message = r.message
            if message.localizedCaseInsensitiveContains("permission denied") {
                throw ShellError.failed("Android doesn’t allow access to this folder.")
            }
            if message.localizedCaseInsensitiveContains("no such file") {
                throw ShellError.failed("This folder doesn’t exist on your phone.")
            }
            throw ShellError.failed(message)
        }
        return files
    }

    func delete(_ serial: String, paths: [String]) async throws {
        let quoted = paths.map(ADB.quote).joined(separator: " ")
        try await shell(serial, "rm -rf \(quoted)", timeout: 120)
    }

    func makeDirectory(_ serial: String, path: String) async throws {
        try await shell(serial, "mkdir -p \(ADB.quote(path))")
    }

    func move(_ serial: String, from: String, to: String) async throws {
        try await shell(serial, "mv \(ADB.quote(from)) \(ADB.quote(to))")
    }

    func pull(_ serial: String, remote: String, to local: URL) async throws {
        let r = try await run(["-s", serial, "pull", "-a", remote, local.path], timeout: nil)
        if !r.ok { throw ShellError.failed(r.message) }
    }

    /// Asks the media scanner to index newly pushed files so they show up in Gallery apps.
    func scanMedia(_ serial: String, path: String) async {
        _ = try? await shell(serial, "am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d \(ADB.quote("file://" + path))", timeout: 10)
    }

    // MARK: Photos

    func recentPhotos(_ serial: String) async throws -> [RemotePhoto] {
        let query = "content query --uri content://media/external/images/media --projection _id:_size:datetaken:date_added:_data --sort 'date_added DESC'"
        if let out = try? await shell(serial, query, timeout: 60) {
            let photos = RemotePhoto.parse(out)
            if !photos.isEmpty { return photos.sorted { $0.date > $1.date } }
        }
        // Fallback: list common camera folders directly.
        var photos: [RemotePhoto] = []
        for folder in ["/sdcard/DCIM/Camera", "/sdcard/Pictures/Screenshots", "/sdcard/DCIM/Screenshots"] {
            if let files = try? await list(serial, path: folder) {
                photos += files.filter { $0.category == .image }.map { RemotePhoto(path: $0.path, size: $0.size, date: $0.sortDate) }
            }
        }
        return photos.sorted { $0.date > $1.date }
    }

    // MARK: Apps

    func launchableApps(_ serial: String) async throws -> [AndroidApp] {
        let userOut = try await shell(serial, "pm list packages -3", timeout: 30)
        let userPackages = Set(userOut.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let s = line.trimmingCharacters(in: .whitespaces)
            return s.hasPrefix("package:") ? String(s.dropFirst("package:".count)) : nil
        })

        let launchOut = (try? await shell(serial, "cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER", timeout: 30)) ?? ""
        var launchable: [String] = []
        var seen = Set<String>()
        for raw in launchOut.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let slash = line.firstIndex(of: "/") else { continue }
            let pkg = String(line[..<slash])
            guard !pkg.isEmpty, !pkg.contains(" "), pkg.contains("."), !seen.contains(pkg) else { continue }
            seen.insert(pkg)
            launchable.append(pkg)
        }
        if launchable.isEmpty { launchable = Array(userPackages) }

        return launchable
            .map { AndroidApp(package: $0, isSystem: !userPackages.contains($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Every installed package's base APK, in one fast query (split APKs are looked up
    /// per app with `splitAPKs`, only when an icon actually needs them).
    func apkPaths(_ serial: String) async -> [String: [String]] {
        guard let out = try? await shell(serial, "pm list packages -f 2>/dev/null", timeout: 30) else { return [:] }
        var map: [String: [String]] = [:]
        for raw in out.split(whereSeparator: \.isNewline) {
            // package:/data/app/~~abc==/com.example-xyz==/base.apk=com.example
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("package:"), let split = line.lastIndex(of: "=") else { continue }
            let base = String(line[line.index(line.startIndex, offsetBy: 8)..<split])
            let package = String(line[line.index(after: split)...])
            guard base.hasSuffix(".apk"), !package.isEmpty else { continue }
            map[package] = [base]
        }
        return map
    }

    /// The split APKs installed next to a base APK (e.g. split_config.xxhdpi.apk).
    func splitAPKs(_ serial: String, base: String) async -> [String] {
        let folder = (base as NSString).deletingLastPathComponent
        guard let out = try? await shell(serial, "ls \(ADB.quote(folder))", timeout: 15) else { return [] }
        return out.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("split_") && $0.hasSuffix(".apk") }
            .sorted()
            .map { folder + "/" + $0 }
    }

    func launchApp(_ serial: String, package: String) async throws {
        try await shell(serial, "monkey -p \(ADB.quote(package)) -c android.intent.category.LAUNCHER 1", timeout: 15)
    }

    func forceStop(_ serial: String, package: String) async throws {
        try await shell(serial, "am force-stop \(ADB.quote(package))")
    }

    func openAppInfo(_ serial: String, package: String) async throws {
        try await shell(serial, "am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d \(ADB.quote("package:" + package))")
    }

    func uninstall(_ serial: String, package: String) async throws {
        let r = try await run(["-s", serial, "uninstall", package], timeout: 60)
        if !r.ok || r.out.contains("Failure") { throw ShellError.failed(r.message) }
    }

    // MARK: Wireless

    func mdnsServices() async -> [MDNSService] {
        guard let r = try? await run(["mdns", "services"], timeout: 8) else { return [] }
        return r.out.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = String(raw)
            guard !line.hasPrefix("List of") else { return nil }
            var parts = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count < 3 { parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init) }
            guard parts.count >= 3, parts[2].contains(":") else { return nil }
            return MDNSService(name: parts[0], type: parts[1], address: parts[2])
        }
    }

    func pair(_ address: String, code: String) async throws {
        let r = try await run(["pair", address, code], timeout: 30)
        let text = r.out + r.err
        guard text.contains("Successfully paired") else {
            throw ShellError.failed(text.contains("Wrong password") ? "The pairing code didn’t match. Try again." : (r.message.isEmpty ? "Pairing failed." : r.message))
        }
    }

    func connect(_ address: String, timeout: TimeInterval = 20) async throws {
        let r = try await run(["connect", address], timeout: timeout)
        let text = (r.out + r.err).lowercased()
        guard text.contains("connected to"), !text.contains("failed"), !text.contains("cannot") else {
            throw ShellError.failed(r.message.isEmpty ? "Couldn’t connect to \(address)." : r.message)
        }
    }

    func disconnect(_ address: String) async {
        _ = try? await run(["disconnect", address], timeout: 10)
    }

    /// Drops and remakes a connection that's stuck ("offline").
    func reconnect(_ serial: String) async {
        _ = try? await run(["-s", serial, "reconnect"], timeout: 8)
    }

    /// Whether the phone still answers on a connection.
    func answers(_ serial: String) async -> Bool {
        (try? await run(["-s", serial, "shell", "true"], timeout: 5))?.ok == true
    }

    /// Where Wireless debugging is listening, turning it on first if it's off. Nil when the phone
    /// isn't on Wi‑Fi or doesn't allow it.
    func wirelessDebugging(_ serial: String) async -> (address: String, ports: [UInt16], mac: String?)? {
        // Some phones don't say the port, so also list what the shell's user (2000, adb) listens on.
        let script = """
        ip -f inet addr show wlan0 2>/dev/null | grep -o 'inet [0-9.]*'; \
        cmd wifi status 2>/dev/null | grep -o 'MAC: [0-9a-fA-F:]*' | head -1; \
        [ "$(settings get global adb_wifi_enabled)" = 1 ] || { settings put global adb_wifi_enabled 1; sleep 2; }; \
        echo "port $(getprop service.adb.tls.port)"; \
        cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | awk '$4=="0A" && $8==2000 {n=split($2,a,":"); print "hex " a[n]}'
        """
        guard let out = try? await shell(serial, script, timeout: 15),
              let address = out.firstMatch(#"inet (\d+\.\d+\.\d+\.\d+)"#)?.first else { return nil }
        var ports: [UInt16] = []
        for line in out.split(whereSeparator: \.isNewline).map(String.init) {
            let port = line.firstMatch(#"^port (\d+)"#)?.first.flatMap { UInt16($0) } ?? line.firstMatch(#"^hex ([0-9A-Fa-f]+)"#)?.first.flatMap { UInt16($0, radix: 16) }
            if let port, port > 1024, !ports.contains(port) { ports.append(port) }
        }
        return (address, ports, out.firstMatch(#"MAC: ([0-9a-fA-F:]{11,17})"#)?.first)
    }

    /// Restarts USB on the phone, like pulling the cable and plugging it back in. Only when the
    /// phone agrees that it's plugged into a computer and that no data is flowing.
    func wakeCable(_ serial: String) async -> Bool {
        let script = """
        s=$(dumpsys usb 2>/dev/null); case "$s" in *kernel_state=DISCONNECTED*) ;; *) exit 0;; esac; \
        case "$s" in *data_role=device*) svc usb resetUsbGadget && echo reset;; esac
        """
        return (try? await shell(serial, script, timeout: 12))?.contains("reset") == true
    }

    func enableTCPIP(_ serial: String, port: Int = 5555) async throws {
        let r = try await run(["-s", serial, "tcpip", String(port)], timeout: 20)
        if !r.ok { throw ShellError.failed(r.message) }
    }

    /// Closes the phone's older adb port again (`adb usb`).
    func usbOnly(_ serial: String) async throws {
        let r = try await run(["-s", serial, "usb"], timeout: 20)
        if !r.ok { throw ShellError.failed(r.message) }
    }

    /// The network ports adb listens on, on the phone, and which start of the phone this is.
    func listening(_ serial: String) async -> (boot: String, ports: [UInt16])? {
        let script = """
        cat /proc/sys/kernel/random/boot_id; \
        cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | awk '$4=="0A" && $8==2000 {n=split($2,a,":"); print "hex " a[n]}'
        """
        guard let out = try? await shell(serial, script, timeout: 10) else { return nil }
        let lines = out.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let boot = lines.first, boot.count >= 32 else { return nil }
        return (boot, lines.compactMap { $0.firstMatch(#"^hex ([0-9A-Fa-f]+)"#)?.first.flatMap { UInt16($0, radix: 16) } })
    }
}
