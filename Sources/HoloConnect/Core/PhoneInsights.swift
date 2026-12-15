import Foundation
import Observation

/// A day in the life of the phone, read from Android's own records: when its screen was on, how
/// the battery went, which apps were used, what fills the storage and what's playing.
struct PhoneInsights: Equatable, Sendable {
    struct BatterySample: Equatable, Codable, Sendable { var date: Date; var level: Int; var charging: Bool }
    struct AppUse: Equatable, Identifiable, Sendable { var package: String; var seconds: TimeInterval; var id: String { package } }
    struct StorageSlice: Equatable, Identifiable, Sendable { var title: String; var bytes: Int64; var id: String { title } }
    struct NowPlaying: Equatable, Sendable { var title: String; var artist: String; var isPlaying: Bool }

    /// Since the phone's day began (about midnight).
    var screenTime: TimeInterval?
    var pickups: Int?
    var apps: [AppUse] = []
    /// The last 24 hours.
    var screenOn: [DateInterval] = []
    var battery: [BatterySample] = []
    var storage: [StorageSlice] = []
    var nowPlaying: NowPlaying?
    /// Wi‑Fi link speed, in Mbps.
    var linkSpeed: Int?

    /// Seconds the screen was on between two moments.
    func screenOnSeconds(in span: DateInterval) -> TimeInterval {
        screenOn.reduce(0) { $0 + ($1.intersection(with: span)?.duration ?? 0) }
    }

    func batterySample(at date: Date) -> BatterySample? {
        battery.last { $0.date <= date } ?? nil
    }
}

/// Keeps `PhoneInsights` fresh while a screen that shows them is open.
@MainActor @Observable
final class InsightsCenter {
    private(set) var current = PhoneInsights()
    @ObservationIgnored private var deviceID: String?

    /// Runs until cancelled: music every few seconds, the rest every minute.
    func watch(_ device: Device, adb: ADB) async {
        if deviceID != device.id {
            deviceID = device.id
            current = PhoneInsights()
            current.battery = Self.savedBattery(device.id)
        }
        if Demo.isOn { current = Demo.insights; return }
        var round = 0
        while !Task.isCancelled {
            await refreshNow(device, adb: adb)
            if round % 12 == 0 { await refreshDay(device, adb: adb) }
            round += 1
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// What's playing and the Wi‑Fi speed.
    func refreshNow(_ device: Device, adb: ADB) async {
        let command = "dumpsys media_session | grep -E 'state=PlaybackState|metadata:'; cmd wifi status 2>/dev/null | grep -oE 'Link speed: [0-9]+' | head -1"
        guard let output = try? await adb.shell(device.serial, command, timeout: 10), deviceID == device.id else { return }
        let playing = InsightsParser.nowPlaying(output)
        if playing != current.nowPlaying { current.nowPlaying = playing }
        let speed = output.firstMatch(#"Link speed: (\d+)"#).flatMap { Int($0[0]) }
        if speed != current.linkSpeed { current.linkSpeed = speed }
    }

    private func refreshDay(_ device: Device, adb: ADB) async {
        // The records are megabytes long, so the phone does the sifting.
        async let usage = try? adb.shell(device.serial, InsightsParser.usageCommand, timeout: 25)
        async let history = try? adb.shell(device.serial, InsightsParser.batteryCommand, timeout: 25)
        async let disk = try? adb.shell(device.serial, "dumpsys diskstats | grep -E '^(App|App Data|App Cache|Photos|Videos|Audio) Size:'", timeout: 15)
        let (usageText, historyText, diskText) = await (usage, history, disk)
        guard deviceID == device.id else { return }
        var next = current
        if let usageText { InsightsParser.usage(usageText, into: &next) }
        if let historyText {
            let fresh = InsightsParser.battery(historyText)
            // Android starts its history over after a full charge; keep what we'd already seen.
            let start = fresh.first?.date ?? .distantFuture
            let cutoff = Date().addingTimeInterval(-86_400 * 1.1)
            next.battery = (next.battery.filter { $0.date < start } + fresh).filter { $0.date > cutoff }
            Self.save(next.battery, device.id)
        }
        if let diskText { next.storage = InsightsParser.storage(diskText, used: device.info.storage?.used) }
        next.nowPlaying = current.nowPlaying
        next.linkSpeed = current.linkSpeed
        if next != current { current = next }
    }

    // MARK: Saved battery history

    private static func historyURL(_ id: String) -> URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!.appendingPathComponent("holo.connect", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("battery-\(id.filter { $0.isLetter || $0.isNumber }).json")
    }

    private static func savedBattery(_ id: String) -> [PhoneInsights.BatterySample] {
        guard let data = try? Data(contentsOf: historyURL(id)) else { return [] }
        return (try? JSONDecoder().decode([PhoneInsights.BatterySample].self, from: data)) ?? []
    }

    private static func save(_ samples: [PhoneInsights.BatterySample], _ id: String) {
        guard let data = try? JSONEncoder().encode(samples) else { return }
        try? data.write(to: historyURL(id))
    }
}

enum InsightsParser {
    // MARK: Usage

    static let usageCommand = """
    echo NOW $(date '+%Y-%m-%d %H:%M:%S'); dumpsys usagestats 2>/dev/null | awk '/Last 24 hour events/{s=1} /In-memory daily/{s=2} /In-memory weekly/{exit} \
    s==1 && /type=SCREEN_(NON_)?INTERACTIVE/{print "E",$1,$2,$3} \
    s==2 && /totalTimeUsed/ && !/totalTimeUsed="00:00"/{print "A",$1,$2} \
    s==2 && /screen-interactive:/{print "S",$2,$4}' 2>/dev/null
    """

    static func usage(_ text: String, into insights: inout PhoneInsights) {
        guard let clock = PhoneClock(text) else { return }
        var events: [(date: Date, on: Bool)] = []
        var apps: [PhoneInsights.AppUse] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ").map(String.init)
            switch fields.first {
            case "E" where fields.count >= 4:
                let stamp = (fields[1] + " " + fields[2]).replacingOccurrences(of: "time=", with: "").replacingOccurrences(of: "\"", with: "")
                if let date = clock.date(stamp, format: "yyyy-MM-dd HH:mm:ss") { events.append((date, fields[3] == "type=SCREEN_INTERACTIVE")) }
            case "A" where fields.count >= 3:
                let package = fields[1].replacingOccurrences(of: "package=", with: "")
                let time = duration(fields[2].replacingOccurrences(of: "totalTimeUsed=", with: ""))
                // Home screens aren't something you use.
                if time >= 60, !package.hasSuffix(".home"), !package.contains("launcher") { apps.append(.init(package: package, seconds: time)) }
            case "S" where fields.count >= 3:
                insights.pickups = Int(fields[1].filter(\.isNumber))
                insights.screenTime = duration(fields[2])
            default: break
            }
        }
        insights.apps = apps.sorted { $0.seconds > $1.seconds }
        insights.screenOn = intervals(events, now: clock.macNow)
    }

    private static func intervals(_ events: [(date: Date, on: Bool)], now: Date) -> [DateInterval] {
        var result: [DateInterval] = []
        var start: Date?
        // If the first thing that happened is the screen going off, it was on when the day began.
        if let first = events.first, !first.on { start = now.addingTimeInterval(-86_400) }
        for event in events {
            if event.on {
                if start == nil { start = event.date }
            } else if let from = start {
                if event.date > from { result.append(DateInterval(start: from, end: event.date)) }
                start = nil
            }
        }
        if let start, start < now { result.append(DateInterval(start: start, end: now)) }
        return result
    }

    /// "06:37" or "1:06:37", with or without quotes.
    static func duration(_ text: String) -> TimeInterval {
        text.replacingOccurrences(of: "\"", with: "").split(separator: ":").reduce(0) { $0 * 60 + (TimeInterval($1) ?? 0) }
    }

    // MARK: Battery

    static let batteryCommand = """
    echo NOW $(date '+%Y-%m-%d %H:%M:%S'); dumpsys batterystats --history 2>/dev/null | awk '/TIME: /{for(i=1;i<NF;i++) if($i ~ /TIME:$/) print "T",$1,$(i+1); next} \
    $1 ~ /^[+-]?[0-9]/ && $3 ~ /^[0-9][0-9][0-9]$/ {l=$3; k=""; for(i=4;i<=NF;i++) if($i ~ /^(status=|[+-]charging$|[+-]plugged$)/) k=k" "$i; if(l!=p || k!=""){print "L",$1,l k; p=l}}'
    """

    static func battery(_ text: String) -> [PhoneInsights.BatterySample] {
        guard let clock = PhoneClock(text) else { return [] }
        var origin: Date?
        var charging = false
        var samples: [PhoneInsights.BatterySample] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ").map(String.init)
            guard fields.count >= 3 else { continue }
            if fields[0] == "T" {
                // Wall-clock marks: everything else is counted from the first one.
                if let date = clock.date(fields[2], format: "yyyy-MM-dd-HH-mm-ss") { origin = date.addingTimeInterval(-offset(fields[1])) }
            } else if fields[0] == "L", let origin, let level = Int(fields[2]), level <= 100 {
                for token in fields.dropFirst(3) {
                    switch token {
                    case "status=charging", "status=full", "+charging", "+plugged": charging = true
                    case "status=discharging", "status=not-charging", "-charging", "-plugged": charging = false
                    default: break
                    }
                }
                samples.append(.init(date: origin.addingTimeInterval(offset(fields[1])), level: level, charging: charging))
            }
        }
        return samples.sorted { $0.date < $1.date }
    }

    /// "+1d2h27m11s829ms" in seconds.
    static func offset(_ text: String) -> TimeInterval {
        var total = 0.0, number = ""
        let characters = Array(text)
        var i = 0
        while i < characters.count {
            let c = characters[i]
            if c.isNumber {
                number.append(c)
            } else if let value = Double(number) {
                if c == "m", i + 1 < characters.count, characters[i + 1] == "s" { total += value / 1000; i += 1 } else {
                    switch c {
                    case "d": total += value * 86_400
                    case "h": total += value * 3600
                    case "m": total += value * 60
                    case "s": total += value
                    default: break
                    }
                }
                number = ""
            }
            i += 1
        }
        return text.hasPrefix("-") ? -total : total
    }

    // MARK: Storage and music

    static func storage(_ text: String, used: Int64?) -> [PhoneInsights.StorageSlice] {
        var sizes: [String: Int64] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.components(separatedBy: " Size: ")
            if parts.count == 2, let bytes = Int64(parts[1].trimmingCharacters(in: .whitespaces)) { sizes[parts[0]] = bytes }
        }
        guard !sizes.isEmpty else { return [] }
        var slices = [
            PhoneInsights.StorageSlice(title: "Apps", bytes: (sizes["App"] ?? 0) + (sizes["App Data"] ?? 0) + (sizes["App Cache"] ?? 0)),
            .init(title: "Videos", bytes: sizes["Videos"] ?? 0),
            .init(title: "Photos", bytes: sizes["Photos"] ?? 0),
            .init(title: "Audio", bytes: sizes["Audio"] ?? 0),
        ]
        if let used {
            let rest = used - slices.reduce(0) { $0 + $1.bytes }
            if rest > 0 { slices.append(.init(title: "System", bytes: rest)) }
        }
        return slices.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    static func nowPlaying(_ text: String) -> PhoneInsights.NowPlaying? {
        // Sessions are listed most recent first: state, then what's loaded.
        var playing = false
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if line.contains("state=PlaybackState") {
                playing = line.contains("state=3") || line.contains("state=PLAYING") || line.contains("PLAYING(3)")
            } else if let match = line.firstMatch(#"metadata: size=\d+, description=(.+)$"#) {
                let parts = match[0].components(separatedBy: ", ")
                guard let title = parts.first, title != "null", !title.isEmpty else { continue }
                let artist = parts.count > 1 && parts[1] != "null" ? parts[1] : ""
                return .init(title: title, artist: artist, isPlaying: playing)
            }
        }
        return nil
    }
}

/// Turns the phone's wall-clock times into the Mac's, whatever time zone or drift it has.
private struct PhoneClock {
    let macNow = Date()
    private let phoneNow: Date
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    /// Reads the "NOW 2026-12-15 18:44:19" line.
    init?(_ text: String) {
        guard let match = text.firstMatch(#"NOW (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)"#),
              let date = Self.parse(match[0], "yyyy-MM-dd HH:mm:ss") else { return nil }
        phoneNow = date
    }

    func date(_ text: String, format: String) -> Date? {
        Self.parse(text, format).map { macNow.addingTimeInterval($0.timeIntervalSince(phoneNow)) }
    }

    private static func parse(_ text: String, _ format: String) -> Date? {
        formatter.dateFormat = format
        return formatter.date(from: text)
    }
}
