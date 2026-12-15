import AppKit
import Foundation
import Observation
import UserNotifications

/// Phone Link–style continuity for the connected phone: universal clipboard,
/// notifications on the Mac, calls and messages.
@MainActor @Observable
final class ContinuityCenter: NSObject {
    // Data
    private(set) var conversations: [Conversation] = []
    private(set) var callLog: [CallRecord] = []
    private(set) var contacts: [PhoneContact] = []
    private(set) var notifications: [PhoneNotification] = []
    private(set) var callState: CallState = .idle
    private(set) var callStartedAt: Date?
    private(set) var isLoadingMessages = false
    private(set) var isLoadingCalls = false
    private(set) var clipboardConnected = false
    var messageError: String?

    /// Unread messages from the last day (older unread promos shouldn't nag).
    var recentUnreadCount: Int {
        let cutoff = Date().addingTimeInterval(-86_400)
        return conversations.reduce(0) { total, conversation in
            total + conversation.messages.filter { $0.isIncoming && !$0.isRead && $0.date > cutoff }.count
        }
    }
    private(set) var contactBook = ContactBook()
    /// Talk on calls from the Mac (Bluetooth hands-free).
    let handsFree = HandsFreeLink()
    /// The call's sound on the Mac's microphone and speakers (over USB or Wi-Fi).
    let callAudio = CallAudioRoute()
    /// Turning Bluetooth on, permission and pairing, for talking on calls from the Mac.
    let bluetoothSetup = BluetoothSetup()
    private(set) var phoneBluetoothAddress: String?

    // Preferences
    var clipboardEnabled = ContinuityCenter.flag("continuity.clipboard", true) {
        didSet { UserDefaults.standard.set(clipboardEnabled, forKey: "continuity.clipboard"); updateClipboard() }
    }
    var macNotificationsEnabled = ContinuityCenter.flag("continuity.notifications", true) {
        didSet {
            UserDefaults.standard.set(macNotificationsEnabled, forKey: "continuity.notifications")
            if macNotificationsEnabled { requestNotificationPermission() }
        }
    }
    var callAlertsEnabled = ContinuityCenter.flag("continuity.calls", true) {
        didSet { UserDefaults.standard.set(callAlertsEnabled, forKey: "continuity.calls") }
    }

    /// App names for notifications, from the Apps library when it's loaded.
    @ObservationIgnored var appName: (String) -> String = { AppNaming.name(for: $0) }
    @ObservationIgnored var appIconImage: (String) -> NSImage? = { _ in nil }
    /// Opens an app (e.g. when a notification is clicked).
    @ObservationIgnored var openApp: (String) -> Void = { _ in }

    /// Another copy of holo.connect was open first (an installed one next to a development build).
    /// It keeps Bluetooth, the clipboard and alerts; this copy takes over when it quits.
    private(set) var standingBy = ContinuityCenter.anotherCopyIsRunning()

    @ObservationIgnored private let clipboard = ClipboardBridge()
    @ObservationIgnored private let callPanel = CallPanelController()
    /// The current call was placed or answered here, so its sound belongs on the Mac.
    @ObservationIgnored private var callAudioWanted = false
    /// The number last dialed from here, for naming the outgoing call.
    @ObservationIgnored private var dialedNumber: String?
    @ObservationIgnored private var polling = false
    @ObservationIgnored private var adb: ADB?
    @ObservationIgnored private var serial: String?
    @ObservationIgnored private var deviceID: String?
    @ObservationIgnored private var phoneName = ""
    @ObservationIgnored private var server: (path: String, version: String)?
    @ObservationIgnored private var loops: [Task<Void, Never>] = []
    @ObservationIgnored private var knownNotifications: [String: String] = [:]
    @ObservationIgnored private var primed = false
    @ObservationIgnored private var lastMessageRefresh = Date.distantPast

    /// macOS notifications only work for a real .app bundle (not `swift run`).
    private static let canUseNotifications = Bundle.main.bundleURL.pathExtension == "app"

    private static func flag(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    override init() {
        super.init()
        clipboard.onStatusChange = { [weak self] connected in self?.clipboardConnected = connected }
        bluetoothSetup.onPaired = { [weak self] in self?.handsFree.reconnect() }
        callPanel.answer = { [weak self] in self?.answerCall() }
        callPanel.decline = { [weak self] in self?.endCall() }
        if Self.canUseNotifications { UNUserNotificationCenter.current().delegate = self }
        if standingBy {
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.takeOverIfAlone() }
            }
        }
    }

    private static func anotherCopyIsRunning() -> Bool {
        let current = NSRunningApplication.current
        let copies = ["com.holo.connect", "com.holo.connect.dev"].flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        return copies.contains { other in
            other.processIdentifier != current.processIdentifier && !other.isTerminated
                && (other.launchDate ?? .distantPast) <= (current.launchDate ?? .distantFuture)
        }
    }

    private func takeOverIfAlone() {
        guard standingBy, !Self.anotherCopyIsRunning() else { return }
        standingBy = false
        updateClipboard()
        if deviceID != nil { handsFree.start(address: phoneBluetoothAddress, name: phoneName) }
    }

    // MARK: Lifecycle

    /// Starts (or retargets) continuity for a phone. Pass nil when no phone is connected.
    func attach(device: Device?, adb: ADB?, serverPath: String?, version: String?) {
        // Demo mode has no real phone: no clipboard, Bluetooth, calls or messages.
        if Demo.isOn { conversations = Demo.conversations; callLog = Demo.calls; notifications = Demo.notifications; return }
        guard let device, let adb else { detach(); return }
        if deviceID == device.id, serial == device.serial { return }
        let sameDevice = deviceID == device.id
        detach(keepData: sameDevice)
        self.adb = adb
        self.serial = device.serial
        self.deviceID = device.id
        self.phoneName = device.name
        if let serverPath, let version { server = (serverPath, version) }
        updateClipboard()
        if macNotificationsEnabled { requestNotificationPermission() }
        let serial = device.serial, name = device.name
        Task { [weak self] in
            let address = (try? await adb.shell(serial, "settings get secure bluetooth_address", timeout: 8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let valid = address?.count == 17 ? address : nil
            guard let self else { return }
            self.phoneBluetoothAddress = valid
            if !self.standingBy { self.handsFree.start(address: valid, name: name) }
        }

        // The hands-free link reports dialing, ringing and answering as they happen.
        handsFree.onCallChange = { [weak self] in Task { await self?.pollCallState() } }
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollCallState()
                // Closer watch during a call, so "Ringing…" and the timer follow the phone.
                let inCall = self?.callState.isIdle == false
                try? await Task.sleep(for: .milliseconds(inCall ? 600 : 1500))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollNotifications()
                try? await Task.sleep(for: .seconds(4))
            }
        })
        loops.append(Task { [weak self] in
            await self?.loadContacts()
            while !Task.isCancelled {
                await self?.refreshMessages()
                try? await Task.sleep(for: .seconds(30))
            }
        })
    }

    func detach(keepData: Bool = false) {
        loops.forEach { $0.cancel() }
        loops.removeAll()
        clipboard.stop()
        handsFree.stop()
        callPanel.hide()
        callState = .idle
        adb = nil
        serial = nil
        deviceID = nil
        primed = false
        if !keepData {
            conversations = []
            callLog = []
            contacts = []
            notifications = []
            knownNotifications = [:]
        }
    }

    // MARK: Clipboard

    private func updateClipboard() {
        guard clipboardEnabled, !standingBy, let adb, let serial, let server else {
            clipboard.stop()
            return
        }
        clipboard.start(serial: serial, adbPath: adb.path, serverPath: server.path, version: server.version)
    }

    // MARK: Messages

    func refreshMessages() async {
        guard let adb, let serial, !isLoadingMessages else { return }
        isLoadingMessages = true
        defer { isLoadingMessages = false }
        do {
            let messages = try await PhoneData.messages(adb, serial: serial)
            conversations = PhoneData.conversations(from: messages, contacts: contactBook)
            messageError = nil
            lastMessageRefresh = Date()
        } catch {
            messageError = error.localizedDescription
        }
    }

    func send(_ text: String, to address: String) async throws {
        guard let adb, let serial else { throw ShellError.failed("No phone connected.") }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        try await PhoneData.sendSMS(adb, serial: serial, to: address, text: body)
        try? await Task.sleep(for: .milliseconds(1500))
        await refreshMessages()
    }

    // MARK: Calls

    func refreshCallLog() async {
        guard let adb, let serial, !isLoadingCalls else { return }
        isLoadingCalls = true
        defer { isLoadingCalls = false }
        if let calls = try? await PhoneData.callLog(adb, serial: serial) {
            callLog = calls.map { record in
                guard record.name == nil, let name = contactBook.name(for: record.number) else { return record }
                return CallRecord(id: record.id, number: record.number, name: name, kind: record.kind, date: record.date, duration: record.duration)
            }
        }
    }

    /// Places a call, with its sound on the Mac.
    func call(_ number: String) {
        let digits = number.filter { $0.isNumber || "+*#".contains($0) }
        guard !digits.isEmpty else { return }
        callAudioWanted = true
        dialedNumber = digits
        if handsFree.isReady {
            handsFree.dial(digits)
            return
        }
        guard let adb, let serial else { return }
        Task { try? await PhoneData.dial(adb, serial: serial, number: digits) }
    }

    /// Answers, with the call's sound on the Mac.
    func answerCall() {
        callAudioWanted = true
        if handsFree.isReady {
            handsFree.answer()
            return
        }
        guard let adb, let serial, case .ringing = callState else { return }
        Task { await PhoneData.answer(adb, serial: serial) }
    }

    func endCall() {
        if handsFree.isReady, handsFree.callActive || handsFree.callSetup != 0 {
            handsFree.end()
            return
        }
        // ENDCALL with no call puts the phone to sleep, so only send it during a call.
        guard let adb, let serial, !callState.isIdle else { return }
        Task { await PhoneData.endCall(adb, serial: serial) }
    }

    /// Moves the current call's sound between the Mac and the phone.
    func toggleCallAudio() {
        if callAudio.isOnMac {
            callAudioWanted = false
            callAudio.stop()
        } else {
            callAudioWanted = true
            startCallAudio()
        }
    }

    private func startCallAudio() {
        guard let adb, let serial, !callState.isIdle else { return }
        callAudio.start(adbPath: adb.path, serial: serial)
    }

    func displayName(for number: String) -> String {
        contactBook.name(for: number) ?? (number.isEmpty ? "Unknown Caller" : number)
    }

    private func pollCallState() async {
        guard let adb, let serial, !polling else { return }
        polling = true
        defer { polling = false }
        let state = refined(await PhoneData.callState(adb, serial: serial))
        // Call audio asked for a moment before the phone was in the call: try again.
        if callAudioWanted, !state.isIdle, callAudio.shouldRetry { startCallAudio() }
        guard state != callState else { return }
        let previous = callState
        callState = state

        switch state {
        case .ringing(let number):
            guard showsCallPanel else { return }
            callPanel.showIncoming(name: callerName(number), detail: number.isEmpty ? "Incoming call" : number)
        case .dialing, .alerting:
            callStartedAt = nil
            // Audio on the Mac from the start, so the ringback tone plays here too.
            if callAudioWanted { startCallAudio() }
            if showsCallPanel {
                callPanel.showOutgoing(name: outgoingName(state.number), status: { if case .alerting = state { return .ringing } else { return .calling } }(),
                                       audio: callAudio,
                                       end: { [weak self] in self?.endCall() },
                                       toggleAudio: { [weak self] in self?.toggleCallAudio() })
            }
        case .active(let number):
            // The call time counts from when it was answered.
            if !previous.isActive { callStartedAt = Date() }
            if callAudioWanted { startCallAudio() }
            if showsCallPanel {
                let name = previous.isOutgoing || (number.isEmpty && dialedNumber != nil) ? outgoingName(number) : callerName(number)
                callPanel.showActive(name: name, since: callStartedAt ?? Date(), audio: callAudio,
                                     end: { [weak self] in self?.endCall() },
                                     toggleAudio: { [weak self] in self?.toggleCallAudio() })
            }
        case .idle:
            callPanel.hide()
            callStartedAt = nil
            callAudioWanted = false
            dialedNumber = nil
            callAudio.stop()
            if previous != .idle {
                try? await Task.sleep(for: .seconds(1))
                await refreshCallLog()
            }
        }
    }

    /// The floating call panel: one copy of the app shows it (this one, for a call placed here).
    private var showsCallPanel: Bool { callAlertsEnabled && (!standingBy || callAudioWanted) }

    private func callerName(_ number: String) -> String {
        if let name = contactBook.name(for: number) { return name }
        // Without a number, the phone's call notification usually carries the caller's name.
        if number.isEmpty, let call = notifications.first(where: { $0.category == "call" }), !call.title.isEmpty { return call.title }
        return number.isEmpty ? "Unknown Caller" : number
    }

    /// Fills in what the telephony registry can't say: whether an off-hook call without a precise
    /// state is still being placed, from the hands-free link's call indicators.
    private func refined(_ state: CallState) -> CallState {
        guard handsFree.isReady else { return state }
        switch state {
        case .active(let number) where !handsFree.callActive:
            if handsFree.callSetup == 2 { return .dialing(number: number) }
            if handsFree.callSetup == 3 { return .alerting(number: number) }
            return state
        case .dialing(let number), .alerting(let number):
            // The link hears the answer first.
            return handsFree.callActive ? .active(number: number) : state
        default:
            return state
        }
    }

    /// Who the outgoing (or just-answered outgoing) call is with.
    var outgoingCallName: String { outgoingName(callState.number) }

    /// The name for an outgoing call: the number dialed here, else the phone's own.
    private func outgoingName(_ number: String) -> String {
        if let dialed = dialedNumber { return callerName(dialed) }
        if !number.isEmpty { return callerName(number) }
        return "Calling"
    }


    // MARK: Calling setup (Bluetooth)

    func refreshCallSetup() async {
        guard !Demo.isOn else { return }
        await bluetoothSetup.refresh(address: phoneBluetoothAddress, adb: adb, serial: serial)
        // Nudge the hands-free link as soon as everything it needs is in place.
        if !standingBy, bluetoothSetup.paired, bluetoothSetup.macBluetoothOn, handsFree.enabled,
           handsFree.status != .connected, handsFree.status != .connecting {
            handsFree.reconnect()
        }
    }

    func turnOnPhoneBluetooth() async {
        guard let adb, let serial else { return }
        await bluetoothSetup.turnOnPhoneBluetooth(adb: adb, serial: serial)
    }

    func pairPhone() {
        guard let address = phoneBluetoothAddress else { return }
        bluetoothSetup.pair(address: address, adb: adb, serial: serial)
    }

    // MARK: Contacts

    func loadContacts() async {
        guard let adb, let serial else { return }
        if let list = try? await PhoneData.contacts(adb, serial: serial) {
            contacts = list
            contactBook = ContactBook(list)
            conversations = conversations.map { var c = $0; c.name = contactBook.name(for: c.address); return c }
        }
    }

    // MARK: Notifications

    private func pollNotifications() async {
        guard let adb, let serial, let list = await PhoneData.notifications(adb, serial: serial) else { return }
        var merged: [PhoneNotification] = []
        for var item in list {
            if let existing = notifications.first(where: { $0.key == item.key }) { item.firstSeen = existing.firstSeen }
            merged.append(item)
        }
        merged.sort { $0.firstSeen > $1.firstSeen }
        let fresh = list.filter { knownNotifications[$0.key] != $0.title + "\u{1}" + $0.text }
        knownNotifications = Dictionary(list.map { ($0.key, $0.title + "\u{1}" + $0.text) }, uniquingKeysWith: { a, _ in a })
        if merged != notifications { notifications = merged }

        // The first pass just learns what's already there; after that, announce new ones.
        guard primed else { primed = true; return }
        guard macNotificationsEnabled, !standingBy else { return }
        for item in fresh where item.category != "call" {
            postMacNotification(item)
        }
        // A new text message: refresh conversations soon.
        if fresh.contains(where: { $0.category == "msg" || $0.package.contains("mms") || $0.package.contains("messaging") }),
           Date().timeIntervalSince(lastMessageRefresh) > 3 {
            await refreshMessages()
        }
    }

    // MARK: macOS notifications

    private func requestNotificationPermission() {
        guard Self.canUseNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func postMacNotification(_ item: PhoneNotification) {
        let content = UNMutableNotificationContent()
        content.title = appName(item.package)
        content.subtitle = item.title
        content.body = item.text
        content.threadIdentifier = item.package
        content.sound = .default
        content.userInfo = ["package": item.package]
        if let image = appIconImage(item.package), let url = Self.temporaryPNG(image, name: item.package),
           let attachment = try? UNNotificationAttachment(identifier: "icon", url: url) {
            content.attachments = [attachment]
        }
        let request = UNNotificationRequest(identifier: "phone-\(item.key.hashValue)", content: content, trigger: nil)
        guard Self.canUseNotifications else { return }
        UNUserNotificationCenter.current().add(request)
    }

    private static func temporaryPNG(_ image: NSImage, name: String) -> URL? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("holo-\(name)-\(UUID().uuidString).png")
        return (try? png.write(to: url)) != nil ? url : nil
    }
}

extension ContinuityCenter: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let package = response.notification.request.content.userInfo["package"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let package { self.openApp(package) }
            }
        }
        completionHandler()
    }
}
