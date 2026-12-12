import Foundation

// MARK: - Models

struct SMSMessage: Identifiable, Hashable, Sendable {
    let id: Int
    let threadID: Int
    let address: String
    let date: Date
    let isIncoming: Bool
    let isRead: Bool
    let body: String
}

struct Conversation: Identifiable, Hashable, Sendable {
    let id: Int // thread id
    let address: String
    var name: String?
    var messages: [SMSMessage] // oldest first
    var title: String { name ?? address }
    var last: SMSMessage? { messages.last }
    var unreadCount: Int { messages.filter { $0.isIncoming && !$0.isRead }.count }
}

struct CallRecord: Identifiable, Hashable, Sendable {
    enum Kind: Int, Sendable { case incoming = 1, outgoing = 2, missed = 3, voicemail = 4, rejected = 5, blocked = 6, other = 0 }
    let id: Int
    let number: String
    let name: String?
    let kind: Kind
    let date: Date
    let duration: Int
    var title: String { (name?.isEmpty == false ? name : nil) ?? (number.isEmpty ? "Unknown" : number) }
}

struct PhoneContact: Identifiable, Hashable, Sendable {
    let name: String
    let number: String
    var id: String { name + "|" + number }
}

struct PhoneNotification: Identifiable, Hashable, Sendable {
    let key: String
    let package: String
    let title: String
    let text: String
    let category: String?
    var firstSeen: Date
    var id: String { key }
}

enum CallState: Equatable, Sendable {
    case idle
    /// An incoming call ringing on the phone.
    case ringing(number: String)
    /// An outgoing call the phone is placing.
    case dialing(number: String)
    /// An outgoing call ringing at the other end.
    case alerting(number: String)
    /// A call in progress (answered).
    case active(number: String)

    var isIdle: Bool { self == .idle }

    /// Placed, not yet answered.
    var isOutgoing: Bool {
        switch self {
        case .dialing, .alerting: true
        default: false
        }
    }

    var isActive: Bool {
        if case .active = self { return true }
        return false
    }

    var number: String {
        switch self {
        case .idle: ""
        case .ringing(let n), .dialing(let n), .alerting(let n), .active(let n): n
        }
    }
}

// MARK: - Queries & actions

/// Reads and acts on phone data through the adb shell (which on this phone holds
/// READ_SMS, SEND_SMS, READ_CALL_LOG, READ_CONTACTS, CALL_PHONE and ANSWER_PHONE_CALLS).
enum PhoneData {
    // MARK: Messages

    static func messages(_ adb: ADB, serial: String, limit: Int = 2000) async throws -> [SMSMessage] {
        let out = try await adb.shell(serial, "content query --uri content://sms --projection _id:thread_id:address:date:type:read:body --sort \(ADB.quote("date DESC LIMIT \(limit)"))", timeout: 60)
        let keys = ["_id", "thread_id", "address", "date", "type", "read", "body"]
        return rows(out, keys: keys).compactMap { row in
            guard let id = Int(row["_id"] ?? ""), let thread = Int(row["thread_id"] ?? ""),
                  let millis = Double(row["date"] ?? "") else { return nil }
            let type = Int(row["type"] ?? "") ?? 1
            guard type == 1 || type == 2 else { return nil } // inbox / sent
            return SMSMessage(id: id, threadID: thread, address: clean(row["address"]),
                              date: Date(timeIntervalSince1970: millis / 1000), isIncoming: type == 1,
                              isRead: row["read"] == "1", body: clean(row["body"]))
        }
    }

    static func conversations(from messages: [SMSMessage], contacts: ContactBook) -> [Conversation] {
        var byThread: [Int: Conversation] = [:]
        for message in messages {
            if byThread[message.threadID] == nil {
                byThread[message.threadID] = Conversation(id: message.threadID, address: message.address,
                                                          name: contacts.name(for: message.address), messages: [])
            }
            byThread[message.threadID]?.messages.append(message)
        }
        return byThread.values
            .map { var c = $0; c.messages.sort { $0.date < $1.date }; return c }
            .sorted { ($0.last?.date ?? .distantPast) > ($1.last?.date ?? .distantPast) }
    }

    /// Sends an SMS through Android's ISms service (transaction 5 = sendTextForSubscriber
    /// on Android 16; long messages use 8 = sendMultipartTextForSubscriber).
    static func sendSMS(_ adb: ADB, serial: String, to address: String, text: String) async throws {
        let subID = Int((try? await adb.shell(serial, "settings get global multi_sim_sms", timeout: 10))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? -1
        let sub = subID > 0 ? subID : 1
        let parts = splitSMS(text)
        let command: String
        if parts.count == 1 {
            command = "service call isms 5 i32 \(sub) s16 com.android.shell i32 -1 s16 \(ADB.quote(address)) i32 -1 s16 \(ADB.quote(text)) i32 0 i32 0 i32 1 i64 0"
        } else {
            let list = parts.map { "s16 \(ADB.quote($0))" }.joined(separator: " ")
            command = "service call isms 8 i32 \(sub) s16 com.android.shell i32 -1 s16 \(ADB.quote(address)) i32 -1 i32 \(parts.count) \(list) i32 -1 i32 -1 i32 1 i64 0"
        }
        let result = try await adb.run(["-s", serial, "shell", command], timeout: 30)
        // "Result: Parcel(00000000    '....')" means no exception was thrown.
        guard result.out.contains("Parcel(00000000") else {
            throw ShellError.failed("Your phone didn’t accept the message. \(result.message)")
        }
    }

    private static func splitSMS(_ text: String) -> [String] {
        let isGSM = text.unicodeScalars.allSatisfy { $0.isASCII }
        let single = isGSM ? 160 : 70, part = isGSM ? 153 : 67
        let chars = Array(text)
        guard chars.count > single else { return [text] }
        return stride(from: 0, to: chars.count, by: part).map { String(chars[$0..<min($0 + part, chars.count)]) }
    }

    // MARK: Calls

    static func callLog(_ adb: ADB, serial: String, limit: Int = 300) async throws -> [CallRecord] {
        let out = try await adb.shell(serial, "content query --uri content://call_log/calls --projection _id:type:date:duration:number:name --sort \(ADB.quote("date DESC LIMIT \(limit)"))", timeout: 60)
        return rows(out, keys: ["_id", "type", "date", "duration", "number", "name"]).compactMap { row in
            guard let id = Int(row["_id"] ?? ""), let millis = Double(row["date"] ?? "") else { return nil }
            let name = clean(row["name"])
            return CallRecord(id: id, number: clean(row["number"]), name: name.isEmpty ? nil : name,
                              kind: CallRecord.Kind(rawValue: Int(row["type"] ?? "") ?? 0) ?? .other,
                              date: Date(timeIntervalSince1970: millis / 1000), duration: Int(row["duration"] ?? "") ?? 0)
        }
    }

    /// The call state from the telephony registry. `mCallState` alone says only idle / ringing /
    /// off-hook (off-hook from the moment a call is dialed), so the precise foreground state
    /// (`mForegroundCallState`: 1 active, 2 holding, 3 dialing, 4 alerting) tells an outgoing call
    /// that hasn't been answered from one in progress. Each SIM slot has its own block.
    static func callState(_ adb: ADB, serial: String) async -> CallState {
        guard let out = try? await adb.shell(serial, "dumpsys telephony.registry | grep -E 'mCallState=|mForegroundCallState=|mCallIncomingNumber='", timeout: 8) else { return .idle }
        return parseCallState(out)
    }

    static func parseCallState(_ out: String) -> CallState {
        struct Slot { var call = 0; var foreground = -1 }
        var slots: [Slot] = []
        var number = ""
        for raw in out.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("mCallState="), let v = Int(line.dropFirst("mCallState=".count)) {
                slots.append(Slot(call: v))
            } else if line.hasPrefix("mForegroundCallState="), let v = Int(line.dropFirst("mForegroundCallState=".count)), !slots.isEmpty {
                slots[slots.count - 1].foreground = v
            } else if line.hasPrefix("mCallIncomingNumber="), number.isEmpty {
                number = String(line.dropFirst("mCallIncomingNumber=".count))
            }
        }
        if slots.contains(where: { $0.call == 1 }) { return .ringing(number: number) }
        guard let offHook = slots.first(where: { $0.call == 2 }) else { return .idle }
        switch offHook.foreground {
        case 3: return .dialing(number: "")
        case 4: return .alerting(number: "")
        default: return .active(number: number)
        }
    }

    static func dial(_ adb: ADB, serial: String, number: String) async throws {
        let digits = number.filter { $0.isNumber || $0 == "+" || $0 == "*" || $0 == "#" }
        guard !digits.isEmpty else { return }
        let uri = "tel:" + digits.replacingOccurrences(of: "#", with: "%23")
        try await adb.shell(serial, "am start -a android.intent.action.CALL -d \(ADB.quote(uri))")
    }

    /// KEYCODE_CALL answers a ringing call; KEYCODE_ENDCALL declines or hangs up.
    static func answer(_ adb: ADB, serial: String) async { await adb.keyEvent(serial, 5) }
    static func endCall(_ adb: ADB, serial: String) async { await adb.keyEvent(serial, 6) }

    // MARK: Contacts

    static func contacts(_ adb: ADB, serial: String) async throws -> [PhoneContact] {
        let out = try await adb.shell(serial, "content query --uri content://com.android.contacts/data/phones --projection display_name:data1", timeout: 60)
        var seen = Set<String>()
        return rows(out, keys: ["display_name", "data1"]).compactMap { row in
            let name = clean(row["display_name"]), number = clean(row["data1"])
            guard !name.isEmpty, !number.isEmpty else { return nil }
            let key = name + ContactBook.normalize(number)
            guard seen.insert(key).inserted else { return nil }
            return PhoneContact(name: name, number: number)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Notifications

    static func notifications(_ adb: ADB, serial: String) async -> [PhoneNotification]? {
        let filter = #"NotificationRecord\(|android\.(title|text|bigText)="#
        guard let out = try? await adb.shell(serial, "dumpsys notification --noredact | grep -E \(ADB.quote(filter))", timeout: 15) else { return nil }
        return parseNotifications(out)
    }

    static func parseNotifications(_ text: String) -> [PhoneNotification] {
        var result: [PhoneNotification] = []
        var seen = Set<String>()
        var current: (key: String, package: String, flags: Int, category: String?)?
        var title = "", body = "", bigText = ""

        func flush() {
            defer { current = nil; title = ""; body = ""; bigText = "" }
            guard let c = current, !seen.contains(c.key) else { return }
            // Skip ongoing (0x2), foreground-service (0x40) and group-summary (0x200) notifications.
            guard c.flags & 0x2 == 0, c.flags & 0x40 == 0, c.flags & 0x200 == 0 else { return }
            guard !(c.package == "android" || c.package.hasPrefix("com.android.systemui")) else { return }
            let text = bigText.isEmpty ? body : bigText
            guard !title.isEmpty || !text.isEmpty else { return }
            seen.insert(c.key)
            result.append(PhoneNotification(key: c.key, package: c.package, title: title, text: text, category: c.category, firstSeen: Date()))
        }

        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.contains("NotificationRecord(") {
                flush()
                guard let package = line.firstMatch(#"pkg=(\S+)"#)?.first,
                      let key = line.firstMatch(#"key=(.+?): Notification\("#)?.first else { continue }
                let flags = Int(line.firstMatch(#"flags=0x([0-9a-fA-F]+)"#)?.first ?? "", radix: 16) ?? 0
                current = (key, package, flags, line.firstMatch(#"category=(\w+)"#)?.first)
            } else if current != nil, let value = extraValue(line) {
                if line.contains("android.title=") { title = value }
                else if line.contains("android.bigText=") { bigText = value }
                else if line.contains("android.text=") { body = value }
            }
        }
        flush()
        return result
    }

    /// "android.title=String (Hello)" → "Hello"
    private static func extraValue(_ line: String) -> String? {
        guard let open = line.firstIndex(of: "(") else { return nil }
        var value = String(line[line.index(after: open)...])
        if value.hasSuffix(")") { value.removeLast() }
        value = value.trimmingCharacters(in: .whitespaces)
        return value == "null" ? "" : value
    }

    // MARK: Parsing helpers

    /// Parses `content query` output. Each row starts with "Row: N"; the last key's value
    /// may run over several lines (message bodies), so continuation lines are kept.
    static func rows(_ text: String, keys: [String]) -> [[String: String]] {
        var rows: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("Row: ") {
                rows.append(line)
            } else if !rows.isEmpty {
                rows[rows.count - 1] += "\n" + line
            }
        }
        return rows.map { row in
            var values: [String: String] = [:]
            var searchStart = row.startIndex
            for (i, key) in keys.enumerated() {
                guard let keyRange = row.range(of: (i == 0 ? " " : ", ") + key + "=", range: searchStart..<row.endIndex) else { continue }
                let valueStart = keyRange.upperBound
                var valueEnd = row.endIndex
                if i + 1 < keys.count, let next = row.range(of: ", " + keys[i + 1] + "=", range: valueStart..<row.endIndex) {
                    valueEnd = next.lowerBound
                }
                values[key] = String(row[valueStart..<valueEnd])
                searchStart = valueEnd
            }
            return values
        }
    }

    private static func clean(_ value: String?) -> String {
        guard let value, value != "NULL" else { return "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Looks up contact names by phone number (matching on the last 10 digits).
struct ContactBook: Sendable {
    private var names: [String: String] = [:]

    init(_ contacts: [PhoneContact] = []) {
        for contact in contacts { names[Self.normalize(contact.number)] = contact.name }
    }

    func name(for number: String) -> String? {
        let key = Self.normalize(number)
        guard !key.isEmpty else { return nil }
        return names[key]
    }

    static func normalize(_ number: String) -> String {
        String(number.filter(\.isNumber).suffix(10))
    }
}
