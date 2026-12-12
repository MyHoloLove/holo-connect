import Foundation
import Observation

/// Watches adb for phones coming and going, and keeps their details fresh.
/// A phone connected over both USB and Wi‑Fi is shown once (grouped by hardware serial).
@MainActor @Observable
final class DeviceManager {
    private(set) var devices: [Device] = []
    /// Phones adb can see but can't use yet (unauthorized, offline…).
    private(set) var pending: [DeviceListing] = []
    /// Phones on the USB bus that adb can't see (usually: USB debugging is off).
    private(set) var unreachableUSB: [USBPhone] = []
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

    private var adb: ADB?
    private var loop: Task<Void, Never>?
    private var isPolling = false
    private var hardwareIDs: [String: String] = [:]
    private var infos: [String: DeviceInfo] = [:]
    private var infoUpdatedAt: [String: Date] = [:]

    func start(adb newADB: ADB?) {
        guard let newADB else {
            loop?.cancel()
            loop = nil
            adb = nil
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
        loop?.cancel()
        loop = Task { [weak self] in
            await newADB.startServer()
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Forces fresh device details (battery, storage…) on the next poll.
    func refreshDetails() {
        infoUpdatedAt.removeAll()
        Task { await poll() }
    }

    func restartServer() {
        guard let adb else { return }
        Task {
            await adb.restartServer()
            hardwareIDs.removeAll()
            refreshDetails()
        }
    }

    private func poll() async {
        guard let adb, !isPolling else { return }
        isPolling = true
        defer { isPolling = false }

        let listings: [DeviceListing]
        do {
            listings = try await adb.listDevices()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            hasPolled = true
            return
        }

        let ready = listings.filter { $0.state == .device }
        let newPending = listings.filter { $0.state != .device }
        if newPending != pending { pending = newPending }

        for listing in ready where hardwareIDs[listing.serial] == nil {
            hardwareIDs[listing.serial] = await adb.hardwareSerial(listing.serial) ?? listing.serial
        }

        var grouped: [String: [Connection]] = [:]
        var order: [String] = []
        for listing in ready {
            let id = hardwareIDs[listing.serial] ?? listing.serial
            if grouped[id] == nil { order.append(id) }
            grouped[id, default: []].append(Connection(serial: listing.serial, kind: listing.isWireless ? .wifi : .usb))
        }

        var next: [Device] = []
        for id in order {
            let connections = (grouped[id] ?? []).sorted { a, b in a.kind == .usb && b.kind != .usb }
            let isStale = infoUpdatedAt[id].map { Date().timeIntervalSince($0) > 30 } ?? true
            if isStale, let serial = connections.first?.serial {
                if let info = try? await adb.deviceInfo(serial) {
                    infos[id] = info
                } else if infos[id] == nil {
                    var fallback = DeviceInfo()
                    fallback.model = ready.first { $0.serial == serial }?.model ?? ""
                    infos[id] = fallback
                }
                infoUpdatedAt[id] = Date()
            }
            next.append(Device(id: id, connections: connections, info: infos[id] ?? DeviceInfo()))
        }

        let previous = devices
        if next != devices {
            devices = next
            onChange?()
        }

        if hasPolled {
            let before = Set(previous.map(\.id))
            let after = Set(next.map(\.id))
            for device in next where !before.contains(device.id) { onConnect?(device) }
            for device in previous where !after.contains(device.id) { onDisconnect?(device) }
        }

        // Only look at the USB bus when adb has nothing to offer.
        let usb = (next.isEmpty && newPending.isEmpty) ? USBDetector.androidPhones() : []
        if usb != unreachableUSB { unreachableUSB = usb }

        let live = Set(listings.map(\.serial))
        hardwareIDs = hardwareIDs.filter { live.contains($0.key) }
        hasPolled = true
    }
}
