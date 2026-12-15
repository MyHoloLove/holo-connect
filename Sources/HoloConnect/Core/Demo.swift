import AppKit
import SwiftUI

/// Sample data for previewing the UI without a phone:
/// `open build/holo.connect.app --args -demo YES`
enum Demo {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "demo") }

    static var device: Device {
        var info = DeviceInfo()
        info.manufacturer = "Google"
        info.brand = "google"
        info.model = "Pixel 9 Pro"
        info.deviceName = "Akira’s Pixel"
        info.androidVersion = "16"
        info.sdk = 36
        info.securityPatch = "2026-11-05"
        info.hardwareSerial = "4A281FDAQ00XYZ"
        info.battery = BatteryInfo(level: 82, isCharging: true, isFull: false, temperature: 31.4)
        info.storage = StorageInfo(total: 256_000_000_000, used: 141_500_000_000, available: 114_500_000_000)
        info.screenWidth = 1280
        info.screenHeight = 2856
        info.wifiIP = "192.168.1.42"
        return Device(id: "demo", connections: [Connection(serial: "demo", kind: .usb)], info: info)
    }

    static func files(in path: String) -> [RemoteFile] {
        let now = Date()
        func f(_ name: String, dir: Bool = false, size: Int64 = 0, daysAgo: Double = 1) -> RemoteFile {
            RemoteFile(path: path + "/" + name, name: name, isDirectory: dir, size: size, modified: now.addingTimeInterval(-daysAgo * 86_400))
        }
        if path == "/sdcard" {
            return ["Alarms", "Android", "DCIM", "Documents", "Download", "Movies", "Music", "Notifications", "Pictures", "Recordings"]
                .enumerated().map { f($1, dir: true, daysAgo: Double($0) * 3 + 1) }
        }
        return [
            f("Screenshots", dir: true, daysAgo: 0.1),
            f("Boarding pass.pdf", size: 412_000, daysAgo: 0.3),
            f("IMG_20261210_184412.jpg", size: 4_812_000, daysAgo: 2),
            f("Trip to Goa.mp4", size: 182_400_000, daysAgo: 4),
            f("Invoice-2026-11.pdf", size: 96_000, daysAgo: 9),
            f("Notes.txt", size: 2_400, daysAgo: 12),
            f("Voice memo 14.m4a", size: 3_100_000, daysAgo: 20),
            f("Presentation.pptx", size: 8_900_000, daysAgo: 31),
            f("Archive.zip", size: 52_000_000, daysAgo: 44),
            f("holo-beta.apk", size: 24_300_000, daysAgo: 60),
        ]
    }

    static var apps: [AndroidApp] {
        let user = ["com.whatsapp", "com.instagram.android", "com.spotify.music", "org.telegram.messenger", "com.netflix.mediaclient",
                    "com.openai.chatgpt", "com.anthropic.claude", "com.duolingo", "com.ubercab", "in.swiggy.android",
                    "com.application.zomato", "com.phonepe.app", "com.reddit.frontpage", "com.linkedin.android", "com.airbnb.android",
                    "com.notion.id", "com.figma.mirror", "com.shazam.android"]
        let system = ["com.android.chrome", "com.google.android.gm", "com.google.android.apps.maps", "com.google.android.youtube",
                      "com.google.android.apps.photos", "com.android.settings", "com.android.vending", "com.google.android.calendar"]
        return (user.map { AndroidApp(package: $0, isSystem: false) } + system.map { AndroidApp(package: $0, isSystem: true) })
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static var photos: [RemotePhoto] {
        (0..<60).map { i in
            RemotePhoto(path: "/sdcard/DCIM/Camera/IMG_\(1000 + i).jpg", size: 3_000_000,
                        date: Date().addingTimeInterval(-Double(i) * 86_400 * 1.7))
        }
    }

    static var insights: PhoneInsights {
        let now = Date(), start = now.addingTimeInterval(-86_400)
        var insights = PhoneInsights()
        insights.screenTime = 3 * 3600 + 24 * 60
        insights.pickups = 61
        insights.apps = [("com.instagram.android", 64), ("com.whatsapp", 47), ("com.google.android.youtube", 38), ("com.android.chrome", 22), ("com.spotify.music", 12)]
            .map { .init(package: $0.0, seconds: Double($0.1) * 60) }
        // Busier in the day than at night.
        for slot in 0..<144 {
            let from = start.addingTimeInterval(Double(slot) * 600)
            let hour = Calendar.current.component(.hour, from: from)
            let share = hour < 7 ? 0.02 : 0.28 + 0.34 * abs(sin(Double(slot) * 0.9)) * (hour > 18 ? 1.4 : 1)
            if sin(Double(slot) * 2.3) > 0.9 - share * 1.8 { insights.screenOn.append(DateInterval(start: from, duration: 600 * min(1, share * 1.5))) }
        }
        var level = 74.0
        for slot in 0...288 {
            let from = start.addingTimeInterval(Double(slot) * 300)
            let hour = Calendar.current.component(.hour, from: from)
            let charging = (1..<4).contains(hour) || (13..<14).contains(hour)
            level = min(100, max(18, level + (charging ? 2.1 : (hour < 7 ? -0.05 : -0.42))))
            insights.battery.append(.init(date: from, level: Int(level), charging: charging))
        }
        insights.storage = [("Apps", 62), ("Photos", 34), ("Videos", 25), ("System", 17), ("Audio", 4)].map { .init(title: $0.0, bytes: Int64($0.1) * 1_000_000_000) }
        insights.nowPlaying = .init(title: "Midnight City", artist: "M83", isPlaying: true)
        insights.linkSpeed = 866
        return insights
    }

    // MARK: People (all made up)

    static var conversations: [Conversation] {
        let threads: [(String, String, [Int], [String])] = [
            ("Maya Chen", "+1 415 555 0132", [0, 0, 1, 1, 2, 3, 3, 4, 5, 6, 6], ["Landed! Grabbing a coffee, see you at 7?"]),
            ("Noah Park", "+1 415 555 0178", [0, 1, 2, 2, 2, 3, 4, 5, 5], ["The photos from Sunday turned out great"]),
            ("Dentist", "+1 415 555 0110", [1, 4], ["Reminder: your appointment is Thursday at 10:30"]),
            ("Ines Duarte", "+1 415 555 0164", [2, 2, 3, 5, 6], ["Can you send me the address again?"]),
        ]
        let now = Date()
        return threads.enumerated().map { index, thread in
            let messages = thread.2.sorted(by: >).enumerated().map { position, daysAgo in
                let last = position == thread.2.count - 1
                return SMSMessage(id: index * 100 + position, threadID: index, address: thread.1,
                                  date: now.addingTimeInterval(-Double(daysAgo) * 86_400 - Double(index + 1) * 2_300 - Double(thread.2.count - position) * 60),
                                  isIncoming: last || position % 3 != 1, isRead: !(last && index < 2), body: last ? thread.3[0] : "Sounds good")
            }
            return Conversation(id: index, address: thread.1, name: thread.0, messages: messages)
        }
    }

    static var calls: [CallRecord] {
        let now = Date()
        return [("Maya Chen", CallRecord.Kind.outgoing, 1.4, 384), ("Noah Park", .missed, 5, 0), ("Ines Duarte", .incoming, 22, 1_260), ("Maya Chen", .incoming, 47, 540), ("Dentist", .outgoing, 70, 95)]
            .enumerated().map { CallRecord(id: $0, number: "+1 415 555 01\(32 + $0)", name: $1.0, kind: $1.1, date: now.addingTimeInterval(-$1.2 * 3600), duration: $1.3) }
    }

    static var notifications: [PhoneNotification] {
        let now = Date()
        return [("com.google.android.calendar", "Design review", "In 30 minutes"), ("com.spotify.music", "New release", "A new album from an artist you follow")]
            .enumerated().map { PhoneNotification(key: "demo-\($0)", package: $1.0, title: $1.1, text: $1.2, category: nil, firstSeen: now.addingTimeInterval(-Double($0) * 1_500 - 300)) }
    }

    /// A lock screen to show in the phone.
    @MainActor static let screen: NSImage? = {
        let renderer = ImageRenderer(content: ZStack(alignment: .top) {
            LinearGradient(colors: [Color(hex: 0x1B2A6B), Color(hex: 0x6C63D9), Color(hex: 0xE59AC4), Color(hex: 0xF8CFA8)], startPoint: .top, endPoint: .bottom)
            Circle().fill(Color(hex: 0xFFE2B8)).frame(width: 210).blur(radius: 2).offset(y: 400)
            Ellipse().fill(Color(hex: 0x2A235E)).frame(width: 700, height: 420).offset(x: -120, y: 600)
            Ellipse().fill(Color(hex: 0x17133B)).frame(width: 760, height: 420).offset(x: 130, y: 670)
            VStack(spacing: 2) {
                Text("Tuesday, 15 December").font(.system(size: 19, weight: .medium))
                Text("9:41").font(.system(size: 96, weight: .light)).tracking(-3)
            }
            .foregroundStyle(.white).padding(.top, 110)
        }
        .frame(width: 400, height: 892).clipped())
        renderer.scale = 2
        return renderer.nsImage
    }()
}
