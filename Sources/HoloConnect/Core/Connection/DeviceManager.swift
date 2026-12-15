import Foundation
import Observation

/// Watches adb for phones coming and going, and keeps their details fresh.
/// A phone connected over both USB and Wi‑Fi is shown once (grouped by hardware serial).
///
/// Nothing here waits for a phone: a connection that has stopped answering can't hold up another
/// one, or a cable that was just plugged in.
@MainActor @Observable
final class DeviceManager {
    private(set) var devices: [Device] = []
    /// Phones adb can see but can't use yet (unauthorized, offline…).
    private(set) var pending: [DeviceListing] = []
    /// Phones on the USB bus that adb can't use (usually: USB debugging is off).
    private(set) var unreachableUSB: [USBPhone] = []
    /// macOS is charging something over USB‑C but blocking its data until you click Allow.
    private(set) var isUSBBlocked = false
    private(set) var hasPolled = false
    private(set) var lastError: String?
    var selectedID: String? { didSet { onChange?() } }
    /// Called whenever the set of phones (or their connections) changes.
    var onChange: (() -> Void)?

    var selected: Device? {
        devices.first { $0.id == selectedID } ?? devices.first
    }

    var onConnect: ((Device) -> Void)?
    var onDisconnect: ((Device) -> Void)?
    var onUSBBlocked: (() -> Void)?
    /// What's remembered about a phone, to show it fully the moment it's back.
    @ObservationIgnored var remembered: (String) -> DeviceInfo? = { _ in nil }
    /// Nothing may interrupt adb right now (a mirror window or a transfer is open).
    @ObservationIgnored var isBusy: () -> Bool = { false }

    private var adb: ADB?
    private var loop: Task<Void, Never>?
    private var isPolling = false
    private var listings: [DeviceListing] = []
    private var hardwareIDs: [String: String] = [:]
    private var infos: [String: DeviceInfo] = [:]
    private var infoUpdatedAt: [String: Date] = [:]
    /// Questions out to phones, by connection or phone.
    private var identifying: Set<String> = []
    private var refreshing: Set<String> = []
    private var goodbyes: [String: Task<Void, Never>] = [:]
    private let usb = USBWatcher()

    // Recovering adb
    private var failures = 0
    private var stuckSince: Date?
    private var blockedSince: Date?
    private var offlineSince: [String: Date] = [:]
    private var lastRestart = Date.distantPast

    func start(adb newADB: ADB?) {
        guard let newADB else {
            loop?.cancel()
            loop = nil
            adb = nil
            listings = []
            devices = []
            pending = []
            return
        }
        if Demo.isOn {
            adb = newADB
            devices = [Demo.device]
            hasPolled = true
            return
        }
        if adb?.path == newADB.path, loop != nil { return }
        adb = newADB
        usb.onChange = { [weak self] in self?.usbChanged() }
        usb.start()
        loop?.cancel()
        loop = Task { [weak self] in
            await newADB.startServer()
            while !Task.isCancelled {
                await self?.poll()
                // Look more often while there's nothing to show.
                let waiting = self?.devices.isEmpty ?? true
                try? await Task.sleep(for: .milliseconds(waiting ? 1000 : 2000))
            }
        }
    }

    /// Looks right now, instead of at the next turn.
    func pollNow() async { await poll() }

    /// A cable was plugged in or pulled out: phones take a moment to offer adb, so look a few times.
    private func usbChanged() {
        Task {
            for delay in [0, 400, 800, 1200] {
                try? await Task.sleep(for: .milliseconds(delay))
                await poll()
            }
        }
    }

    /// Tells which phone a connection belongs to, when whoever made it knows.
    func note(_ serial: String, is id: String) { hardwareIDs[serial] = id }

    /// Forces fresh device details (battery, storage…) on the next poll.
    func refreshDetails() {
        infoUpdatedAt.removeAll()
        Task { await poll() }
    }

    func restartServer() { Task { await restartServerNow() } }

    func restartServerNow() async {
        guard let adb else { return }
        ConnectionLog.note("restarting adb")
        lastRestart = Date()
        await adb.restartServer()
        hardwareIDs.removeAll()
        refreshDetails()
    }

    /// adb's background server keeps the identity of the app that started it. After an update, macOS
    /// no longer knows that identity and silently drops everything the server sends over the local
    /// network, so this app can reach the phone and adb can't. A server this app starts is fine.
    func adoptServer() async -> Bool {
        guard Date().timeIntervalSince(lastRestart) > 20 else { return false }
        ConnectionLog.note("macOS is blocking adb (it was started by an earlier copy of the app)")
        await restartServerNow()
        return true
    }

    // MARK: Looking

    private func poll() async {
        guard let adb, !isPolling else { return }
        isPolling = true
        defer { isPolling = false }

        do {
            listings = try await adb.listDevices()
            lastError = nil
            failures = 0
        } catch {
            // adb itself isn't answering. Twice in a row means it's stuck, so start it again.
            lastError = error.localizedDescription
            hasPolled = true
            failures += 1
            if failures >= 2, Date().timeIntervalSince(lastRestart) > 15 {
                failures = 0
                restartServer()
            }
            return
        }

        let newPending = listings.filter { $0.state != .device }
        if newPending != pending {
            pending = newPending
            if !newPending.isEmpty { ConnectionLog.note("adb sees, but can't use yet: \(newPending.map { "\($0.serial) (\($0.state.rawValue))" }.joined(separator: ", "))") }
        }
        let live = Set(listings.map(\.serial))
        hardwareIDs = hardwareIDs.filter { live.contains($0.key) }
        for listing in listings where listing.state == .device && hardwareIDs[listing.serial] == nil { identify(listing, adb) }

        rebuild()
        hasPolled = true
        checkUSB(adb)
        reviveOffline(adb)
    }

    /// Finds out which phone a connection belongs to. Usually its name says.
    private func identify(_ listing: DeviceListing, _ adb: ADB) {
        if let id = listing.knownID {
            hardwareIDs[listing.serial] = id
            return
        }
        guard identifying.insert(listing.serial).inserted else { return }
        Task {
            let id = await adb.hardwareSerial(listing.serial)
            identifying.remove(listing.serial)
            guard let id else { return } // asked again at the next turn
            hardwareIDs[listing.serial] = id
            rebuild()
        }
    }

    private func refresh(_ id: String, over serial: String, _ adb: ADB) {
        guard refreshing.insert(id).inserted else { return }
        Task {
            let info = try? await adb.deviceInfo(serial)
            refreshing.remove(id)
            infoUpdatedAt[id] = Date()
            if let info {
                infos[id] = info
            } else if infos[id] == nil, remembered(id) == nil {
                var fallback = DeviceInfo()
                fallback.model = listings.first { $0.serial == serial }?.model ?? ""
                infos[id] = fallback
            }
            rebuild()
        }
    }

    private func rebuild() {
        guard let adb, !Demo.isOn else { return }
        var grouped: [String: [Connection]] = [:]
        var order: [String] = []
        for listing in listings where listing.state == .device {
            guard let id = hardwareIDs[listing.serial] else { continue }
            if grouped[id] == nil { order.append(id) }
            grouped[id, default: []].append(Connection(serial: listing.serial, kind: listing.isWireless ? .wifi : .usb))
        }

        var next: [Device] = []
        for id in order {
            let connections = (grouped[id] ?? []).sorted { a, b in a.kind == .usb && b.kind != .usb }
            let isStale = infoUpdatedAt[id].map { Date().timeIntervalSince($0) > 30 } ?? true
            if isStale, let serial = connections.first?.serial { refresh(id, over: serial, adb) }
            // A phone seen for the first time waits until it has said what it is.
            guard let info = infos[id] ?? remembered(id) else { continue }
            next.append(Device(id: id, connections: connections, info: info))
        }

        guard next != devices else { return }
        let previous = devices
        devices = next
        onChange?()
        announce(from: previous, to: next)
    }

    private func announce(from previous: [Device], to next: [Device]) {
        for device in next {
            let before = previous.first { $0.id == device.id }
            if before?.connections != device.connections {
                ConnectionLog.note("\(device.name): connected over \(device.connections.map { "\($0.kind == .usb ? "USB" : "Wi‑Fi") (\($0.serial))" }.joined(separator: " and "))")
            }
            guard before == nil else { continue }
            // Back within a moment (the cable came out, adb restarted): nothing to report.
            if let goodbye = goodbyes.removeValue(forKey: device.id) { goodbye.cancel() } else if hasPolled { onConnect?(device) }
        }
        for device in previous where !next.contains(where: { $0.id == device.id }) {
            ConnectionLog.note("\(device.name): disconnected")
            goodbyes[device.id] = Task {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                goodbyes[device.id] = nil
                onDisconnect?(device)
            }
        }
    }

    // MARK: Recovering

    /// A phone that offers USB debugging but that adb doesn't list means adb missed it, which
    /// happens after sleep and with some hubs. Starting adb again finds it.
    private func checkUSB(_ adb: ADB) {
        let listed = listings.contains { !$0.isWireless }
        let phones = listed ? [] : USBDetector.androidPhones()
        checkBlocked(listed: listed)
        let off = phones.filter { !$0.hasDebugging }
        if off != unreachableUSB {
            unreachableUSB = off
            if let phone = off.first { ConnectionLog.note("\(phone.name) is plugged in, but USB debugging is off") }
        }
        guard phones.contains(where: \.hasDebugging) else { stuckSince = nil; return }
        let since = stuckSince ?? Date()
        stuckSince = since
        guard Date().timeIntervalSince(since) > 4, Date().timeIntervalSince(lastRestart) > 20, !isBusy() else { return }
        ConnectionLog.note("a phone is plugged in with USB debugging on, but adb missed it")
        stuckSince = nil
        restartServer()
    }

    private func checkBlocked(listed: Bool) {
        guard !listed, USBDetector.silentCable() == .blocked else {
            blockedSince = nil
            if isUSBBlocked { isUSBBlocked = false; ConnectionLog.note("macOS is letting the cable through") }
            return
        }
        // Every accessory is held for a moment while macOS looks it up.
        let since = blockedSince ?? Date()
        blockedSince = since
        guard !isUSBBlocked, Date().timeIntervalSince(since) > 3 else { return }
        isUSBBlocked = true
        ConnectionLog.note("macOS is blocking something on USB-C until it's allowed (Privacy & Security, Allow accessories to connect)")
        onUSBBlocked?()
    }

    private func reviveOffline(_ adb: ADB) {
        let offline = listings.filter { $0.state == .offline }.map(\.serial)
        offlineSince = offlineSince.filter { offline.contains($0.key) }
        for serial in offline {
            guard let since = offlineSince[serial] else { offlineSince[serial] = Date(); continue }
            guard Date().timeIntervalSince(since) > 3 else { continue }
            offlineSince[serial] = Date()
            ConnectionLog.note("\(serial) is offline, reconnecting it")
            // Over Wi‑Fi, drop it: the keeper makes a fresh connection.
            Task { if serial.contains(":") { await adb.disconnect(serial) } else { await adb.reconnect(serial) } }
        }
    }
}
