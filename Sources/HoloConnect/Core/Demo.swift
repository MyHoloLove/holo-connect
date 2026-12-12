import Foundation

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
}
