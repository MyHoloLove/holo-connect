import Foundation

/// What happened while finding and connecting phones, for working out why one didn't:
/// ~/Library/Logs/holo.connect/connection.log. Stays on this Mac.
enum ConnectionLog {
    private static let queue = DispatchQueue(label: "holo.connection-log")
    private static let last = Box("")

    static func note(_ message: String) {
        // The same thing over and over (a phone that stays away) is written once.
        guard last.value != message else { return }
        last.value = message
        let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current))
        let line = stamp + "  " + message + "\n"
        queue.async {
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/holo.connect", isDirectory: true)
            let file = folder.appendingPathComponent("connection.log")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size > 400_000 {
                try? FileManager.default.removeItem(at: file)
            }
            if let handle = try? FileHandle(forWritingTo: file) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            } else {
                try? Data(line.utf8).write(to: file)
            }
        }
    }
}
