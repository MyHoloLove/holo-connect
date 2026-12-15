import Foundation
import UniformTypeIdentifiers

// MARK: - Devices

struct DeviceListing: Hashable, Sendable {
    enum State: String, Sendable {
        case device, unauthorized, offline, noPermissions, authorizing, other
    }

    let serial: String
    let state: State
    let model: String?

    var isWireless: Bool { serial.contains(":") || serial.contains("._adb") }

    /// The phone's own serial number, when adb's name for it says so: USB connections are named
    /// after it, and ones found on the network are "adb-<serial>-<random>._adb-tls-connect._tcp".
    var knownID: String? {
        if !isWireless { return serial }
        guard serial.hasPrefix("adb-"), let service = serial.range(of: "._adb") else { return nil }
        let name = serial[serial.index(serial.startIndex, offsetBy: 4)..<service.lowerBound]
        guard serial.contains("._adb-tls"), let dash = name.lastIndex(of: "-") else { return String(name) }
        return String(name[..<dash])
    }

    static func parse(_ text: String) -> [DeviceListing] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("List of devices"), !line.hasPrefix("*") else { return nil }
            // A name found on the network can have a space in it: "adb-a1b2c3-AbC (2)._adb-tls-connect._tcp".
            guard let match = line.firstMatch(#"^(\S+(?: \(\d+\)\S*)?)\s+(\S+)(.*)$"#) else { return nil }
            let parts = [match[0], match[1]] + match[2].split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            let state: State = switch parts[1] {
            case "device": .device
            case "unauthorized": .unauthorized
            case "offline": .offline
            case "no": .noPermissions
            case "authorizing": .authorizing
            default: .other
            }
            var values: [String: String] = [:]
            for part in parts.dropFirst(2) {
                if let i = part.firstIndex(of: ":") {
                    values[String(part[..<i])] = String(part[part.index(after: i)...])
                }
            }
            return DeviceListing(serial: parts[0], state: state, model: values["model"]?.replacingOccurrences(of: "_", with: " "))
        }
    }
}

struct BatteryInfo: Codable, Hashable, Sendable {
    var level: Int
    var isCharging: Bool
    var isFull: Bool
    var temperature: Double?
}

struct StorageInfo: Codable, Hashable, Sendable {
    var total: Int64
    var used: Int64
    var available: Int64
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

struct DeviceInfo: Codable, Hashable, Sendable {
    var manufacturer = ""
    var brand = ""
    var model = ""
    var marketName: String?
    var deviceName: String?
    var androidVersion = ""
    var sdk = 0
    var hardwareSerial: String?
    var securityPatch: String?
    var battery: BatteryInfo?
    var storage: StorageInfo?
    var screenWidth: Int?
    var screenHeight: Int?
    var wifiIP: String?

    var displayName: String {
        if let d = deviceName, !d.isEmpty { return d }
        if let m = marketName, !m.isEmpty { return m }
        let maker = manufacturer.prefix(1).uppercased() + manufacturer.dropFirst()
        if model.isEmpty { return "Android Phone" }
        return model.lowercased().hasPrefix(manufacturer.lowercased()) ? model : "\(maker) \(model)"
    }

    var maker: String {
        let m = manufacturer.isEmpty ? brand : manufacturer
        return m.prefix(1).uppercased() + m.dropFirst()
    }

    /// Screen aspect ratio as width / height, defaulting to a modern 20:9 phone.
    var aspectRatio: CGFloat {
        guard let w = screenWidth, let h = screenHeight, w > 0, h > 0 else { return 9.0 / 20.0 }
        return CGFloat(min(w, h)) / CGFloat(max(w, h))
    }

    static func parse(_ text: String) -> DeviceInfo {
        var sections: [String: [String]] = [:]
        var current = "PROPS"
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if line.hasPrefix("@@RELAY_") {
                current = String(line.dropFirst("@@RELAY_".count)).trimmingCharacters(in: .whitespaces)
                continue
            }
            sections[current, default: []].append(line)
        }

        var props: [String: String] = [:]
        for line in sections["PROPS"] ?? [] {
            // [ro.product.model]: [Pixel 7]
            guard line.hasPrefix("["), let sep = line.range(of: "]: [") else { continue }
            let key = String(line[line.index(after: line.startIndex)..<sep.lowerBound])
            var value = String(line[sep.upperBound...])
            if value.hasSuffix("]") { value.removeLast() }
            props[key] = value
        }

        var info = DeviceInfo()
        info.manufacturer = props["ro.product.manufacturer"] ?? ""
        info.brand = props["ro.product.brand"] ?? ""
        info.model = props["ro.product.model"] ?? ""
        info.marketName = ["ro.product.marketname", "ro.product.vendor.marketname", "ro.product.odm.marketname", "ro.config.marketing_name"]
            .lazy.compactMap { props[$0] }.first { !$0.isEmpty }
        info.androidVersion = props["ro.build.version.release"] ?? ""
        info.sdk = Int(props["ro.build.version.sdk"] ?? "") ?? 0
        info.hardwareSerial = props["ro.serialno"] ?? props["ro.boot.serialno"]
        info.securityPatch = props["ro.build.version.security_patch"]

        // Battery
        var battery: [String: String] = [:]
        for line in sections["BATTERY"] ?? [] {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, battery[parts[0]] == nil { battery[parts[0]] = parts[1] }
        }
        if let level = Int(battery["level"] ?? "") {
            let scale = Int(battery["scale"] ?? "") ?? 100
            let status = Int(battery["status"] ?? "") ?? 1
            let plugged = ["AC powered", "USB powered", "Wireless powered", "Dock powered"].contains { battery[$0] == "true" }
            info.battery = BatteryInfo(
                level: scale > 0 ? Int((Double(level) / Double(scale) * 100).rounded()) : level,
                isCharging: status == 2 || (plugged && status != 3 && status != 4),
                isFull: status == 5,
                temperature: Double(battery["temperature"] ?? "").map { $0 / 10 }
            )
        }

        // Storage (df -k)
        if let line = (sections["DF"] ?? []).last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("Filesystem") }) {
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if cols.count >= 4, let total = Int64(cols[1]), let used = Int64(cols[2]), let avail = Int64(cols[3]) {
                info.storage = StorageInfo(total: total * 1024, used: used * 1024, available: avail * 1024)
            }
        }

        // Screen size: prefer the physical size.
        let wm = (sections["WM"] ?? []).joined(separator: "\n")
        if let match = wm.firstMatch(#"Physical size:\s*(\d+)x(\d+)"#) {
            info.screenWidth = Int(match[0])
            info.screenHeight = Int(match[1])
        }

        if let name = sections["NAME"]?.first(where: { !$0.isEmpty })?.trimmingCharacters(in: .whitespaces),
           name != "null", !name.isEmpty {
            info.deviceName = name
        }

        let ip = (sections["IP"] ?? []).joined(separator: "\n")
        if let match = ip.firstMatch(#"inet (\d+\.\d+\.\d+\.\d+)"#) {
            info.wifiIP = match[0]
        }
        return info
    }
}

struct Connection: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case usb, wifi }
    let serial: String
    let kind: Kind
}

struct Device: Identifiable, Hashable, Sendable {
    let id: String
    var connections: [Connection]
    var info: DeviceInfo

    /// The adb serial to talk to — USB is preferred because it's much faster.
    var serial: String { connections.first?.serial ?? id }
    var isUSB: Bool { connections.contains { $0.kind == .usb } }
    var isWireless: Bool { connections.contains { $0.kind == .wifi } }
    var name: String { info.displayName }
    var connectionLabel: String { isUSB ? "USB" : "Wi‑Fi" }
    var connectionSymbol: String { isUSB ? "cable.connector" : "wifi" }
}

// MARK: - Files

enum FileCategory {
    case folder, image, video, audio, pdf, document, archive, apk, text, other

    init(name: String, isDirectory: Bool) {
        if isDirectory { self = .folder; return }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "dng", "tif", "tiff", "raw": self = .image
        case "mp4", "mov", "mkv", "webm", "3gp", "avi", "m4v": self = .video
        case "mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "amr": self = .audio
        case "pdf": self = .pdf
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "odt", "rtf", "csv": self = .document
        case "zip", "rar", "7z", "tar", "gz", "tgz", "xz", "bz2": self = .archive
        case "apk", "apks", "xapk": self = .apk
        case "txt", "md", "json", "xml", "log", "html", "htm", "yml", "yaml": self = .text
        default: self = .other
        }
    }

    var isPreviewableImage: Bool { self == .image }
}

struct RemoteFile: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: Int64
    let modified: Date?
    let kind: String

    var id: String { path }
    var ext: String { (name as NSString).pathExtension.lowercased() }
    var sortDate: Date { modified ?? .distantPast }
    var isHidden: Bool { name.hasPrefix(".") }
    var category: FileCategory { FileCategory(name: name, isDirectory: isDirectory) }

    init(path: String, name: String, isDirectory: Bool, isSymlink: Bool = false, size: Int64, modified: Date?) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modified = modified
        if isDirectory {
            kind = "Folder"
        } else {
            let ext = (name as NSString).pathExtension.lowercased()
            if ext == "apk" { kind = "Android App" }
            else if let type = UTType(filenameExtension: ext), let desc = type.localizedDescription, !ext.isEmpty { kind = desc.prefix(1).uppercased() + desc.dropFirst() }
            else { kind = ext.isEmpty ? "Document" : "\(ext.uppercased()) File" }
        }
    }

    private static let lsPattern = try! NSRegularExpression(
        pattern: #"^([dlcbps-])[rwxsStT-]{9}\S*\s+\d+\s+\S+\s+\S+\s+(\d+)(?:,\s*\d+)?\s+(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})\s(.+)$"#
    )

    private static let lsDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    /// Parses toybox `ls -la` output.
    static func parseListing(_ text: String, in directory: String) -> [RemoteFile] {
        var base = directory
        while base.count > 1 && base.hasSuffix("/") { base.removeLast() }
        var files: [RemoteFile] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let ns = line as NSString
            guard let m = lsPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let type = ns.substring(with: m.range(at: 1))
            let size = Int64(ns.substring(with: m.range(at: 2))) ?? 0
            let date = lsDate.date(from: ns.substring(with: m.range(at: 3)).replacingOccurrences(of: "  ", with: " "))
            var name = ns.substring(with: m.range(at: 4))
            let isLink = type == "l"
            if isLink, let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            guard name != ".", name != ".." else { continue }
            let isDir = type == "d" || (isLink && (name as NSString).pathExtension.isEmpty)
            let path = base == "/" ? "/" + name : base + "/" + name
            files.append(RemoteFile(path: path, name: name, isDirectory: isDir, isSymlink: isLink, size: size, modified: date))
        }
        return files
    }
}

struct RemotePhoto: Identifiable, Hashable, Sendable {
    let path: String
    let size: Int64
    let date: Date
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }

    var asFile: RemoteFile {
        RemoteFile(path: path, name: name, isDirectory: false, size: size, modified: date)
    }

    /// Parses `content query` rows from the media store.
    static func parse(_ text: String) -> [RemotePhoto] {
        var photos: [RemotePhoto] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard line.hasPrefix("Row:"), let dataRange = line.range(of: "_data=") else { continue }
            let path = String(line[dataRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard path.hasPrefix("/"), !path.contains("/.thumbnails/") else { continue }
            let head = String(line[..<dataRange.lowerBound])
            let size = Int64(head.firstMatch(#"_size=(\d+)"#)?[0] ?? "") ?? 0
            let taken = Double(head.firstMatch(#"datetaken=(\d+)"#)?[0] ?? "")
            let added = Double(head.firstMatch(#"date_added=(\d+)"#)?[0] ?? "")
            let date: Date
            if let taken, taken > 0 { date = Date(timeIntervalSince1970: taken / 1000) }
            else if let added { date = Date(timeIntervalSince1970: added) }
            else { date = .distantPast }
            photos.append(RemotePhoto(path: path, size: size, date: date))
        }
        return photos
    }
}

// MARK: - Apps

struct AndroidApp: Identifiable, Hashable, Sendable {
    let package: String
    let isSystem: Bool
    let name: String
    var id: String { package }

    /// True when `name` is the app's real label rather than a guess from its package name.
    let hasRealName: Bool

    init(package: String, isSystem: Bool, label: String? = nil) {
        self.package = package
        self.isSystem = isSystem
        self.name = label ?? AppNaming.name(for: package)
        self.hasRealName = label != nil
    }
}

enum AppNaming {
    private static let known: [String: String] = [
        "com.whatsapp": "WhatsApp", "com.whatsapp.w4b": "WhatsApp Business",
        "com.instagram.android": "Instagram", "com.facebook.katana": "Facebook", "com.facebook.orca": "Messenger",
        "com.google.android.youtube": "YouTube", "com.google.android.apps.youtube.music": "YouTube Music",
        "com.android.chrome": "Chrome", "com.google.android.gm": "Gmail", "com.google.android.apps.maps": "Maps",
        "com.google.android.apps.photos": "Google Photos", "com.google.android.apps.docs": "Drive",
        "com.google.android.calendar": "Calendar", "com.google.android.apps.messaging": "Messages",
        "com.google.android.dialer": "Phone", "com.google.android.contacts": "Contacts",
        "com.google.android.GoogleCamera": "Camera", "com.android.camera": "Camera", "com.sec.android.app.camera": "Camera",
        "com.android.settings": "Settings", "com.android.vending": "Play Store", "com.google.android.googlequicksearchbox": "Google",
        "com.google.android.apps.nbu.paisa.user": "Google Pay", "com.google.android.keep": "Keep",
        "com.google.android.deskclock": "Clock", "com.google.android.calculator": "Calculator",
        "com.google.android.apps.tachyon": "Meet", "com.google.android.apps.meetings": "Meet",
        "com.spotify.music": "Spotify", "org.telegram.messenger": "Telegram", "com.netflix.mediaclient": "Netflix",
        "com.twitter.android": "X", "com.zhiliaoapp.musically": "TikTok", "com.snapchat.android": "Snapchat",
        "com.discord": "Discord", "com.Slack": "Slack", "us.zoom.videomeetings": "Zoom",
        "com.microsoft.teams": "Teams", "com.microsoft.office.outlook": "Outlook", "com.microsoft.office.officehubrow": "Microsoft 365",
        "com.ubercab": "Uber", "com.amazon.mShop.android.shopping": "Amazon", "com.amazon.avod.thirdpartyclient": "Prime Video",
        "com.pinterest": "Pinterest", "com.reddit.frontpage": "Reddit", "com.linkedin.android": "LinkedIn",
        "net.one97.paytm": "Paytm", "com.phonepe.app": "PhonePe", "in.swiggy.android": "Swiggy",
        "com.application.zomato": "Zomato", "com.flipkart.android": "Flipkart", "in.startv.hotstar": "Hotstar",
        "com.jio.media.jiobeats": "JioSaavn", "com.openai.chatgpt": "ChatGPT", "com.anthropic.claude": "Claude",
        "com.duolingo": "Duolingo", "com.airbnb.android": "Airbnb", "com.booking": "Booking.com",
        "com.shazam.android": "Shazam", "com.truecaller": "Truecaller", "com.samsung.android.messaging": "Messages",
        "com.sec.android.gallery3d": "Gallery", "com.miui.gallery": "Gallery", "com.google.android.apps.authenticator2": "Authenticator",
    ]

    private static let filler: Set<String> = ["com", "org", "net", "in", "co", "io", "app", "apps", "android", "mobile", "client", "main", "free", "global", "lite", "google", "sec", "samsung", "miui", "us", "de", "uk"]

    static func name(for package: String) -> String {
        if let known = known[package] { return known }
        let parts = package.split(separator: ".").map(String.init)
        let meaningful = parts.reversed().first { !filler.contains($0.lowercased()) && $0.count > 1 } ?? parts.last ?? package
        // Split camelCase and underscores, then title-case.
        var words: [String] = []
        var current = ""
        for ch in meaningful {
            if ch == "_" || ch == "-" {
                if !current.isEmpty { words.append(current); current = "" }
            } else if ch.isUppercase, let last = current.last, last.isLowercase {
                words.append(current); current = String(ch)
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

// MARK: - Navigation

enum StorageLocation: String, CaseIterable, Identifiable, Hashable {
    case internalStorage, camera, downloads, documents, pictures, movies, music

    var id: String { rawValue }

    var title: String {
        switch self {
        case .internalStorage: "Internal Storage"
        case .camera: "Camera"
        case .downloads: "Downloads"
        case .documents: "Documents"
        case .pictures: "Pictures"
        case .movies: "Movies"
        case .music: "Music"
        }
    }

    var path: String {
        switch self {
        case .internalStorage: "/sdcard"
        case .camera: "/sdcard/DCIM"
        case .downloads: "/sdcard/Download"
        case .documents: "/sdcard/Documents"
        case .pictures: "/sdcard/Pictures"
        case .movies: "/sdcard/Movies"
        case .music: "/sdcard/Music"
        }
    }

    var symbol: String {
        switch self {
        case .internalStorage: "internaldrive"
        case .camera: "camera"
        case .downloads: "arrow.down.circle"
        case .documents: "doc"
        case .pictures: "photo"
        case .movies: "film"
        case .music: "music.note"
        }
    }
}

enum SidebarItem: Hashable {
    case overview, mirroring, apps, photos, wireless
    case messages, calls, notifications
    case location(StorageLocation)
}

// MARK: - Helpers

extension String {
    /// Returns the capture groups of the first regex match.
    func firstMatch(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = self as NSString
        guard let m = regex.firstMatch(in: self, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<max(m.numberOfRanges, 1)).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func shortDate(_ date: Date?) -> String {
        guard let date, date != .distantPast else { return "--" }
        if Calendar.current.isDateInToday(date) {
            return "Today at " + date.formatted(date: .omitted, time: .shortened)
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Yesterday at " + date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
