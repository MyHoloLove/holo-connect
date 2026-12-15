import AppKit
import Foundation
import Network
import Observation

/// Remembers phones and keeps them connected. It never stops looking:
///
/// - It listens for phones announcing themselves, and asks the last known address of each saved
///   phone every few seconds, so one that comes back is connected within moments.
/// - A phone that's on the network but not where it was is tracked down: by its hardware address
///   when it has a new IP address, and by asking its ports when Android has picked a new one.
/// - Waking the Mac, joining a network or losing a connection makes it look again at once.
/// - If macOS blocks adb, though not the app, from the network, adb is started again.
/// - A dead Wi‑Fi connection is noticed and dropped, so it can be replaced.
/// - A cable that charges but carries no data is restarted from the phone, over Wi‑Fi.
/// - Plugging a phone in also gets its Wi‑Fi connection ready, so the cable can come out.
/// - Android turns Wireless debugging off whenever the phone leaves Wi‑Fi. While connected, a tiny
///   watcher on the phone turns it back on when that happens.
@MainActor @Observable
final class ConnectionKeeper {
    enum Status: Equatable {
        case connected
        case connecting
        case searching
        /// It's on this network. Working out where Android put its connection this time.
        case locating
        /// It's on this network, but Wireless debugging is off.
        case debuggingOff
        /// It no longer accepts this Mac.
        case needsPairing
        /// Not looking: automatic connection is off, or you disconnected it.
        case paused
    }

    private(set) var phones: [KnownPhone] = KnownPhones.load()
    private(set) var status: [String: Status] = [:]
    /// macOS isn't letting the app look around the local network.
    private(set) var isNetworkDenied = false

    /// Let the phone turn Wireless debugging back on after it has been off Wi‑Fi.
    var staysReachable = UserDefaults.standard.object(forKey: "phones.staysReachable") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(staysReachable, forKey: "phones.staysReachable")
            watched.removeAll()
            if let adb { for device in devices?.devices ?? [] { tend(device, adb) } }
        }
    }

    @ObservationIgnored private var adb: ADB?
    @ObservationIgnored private weak var devices: DeviceManager?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private let finder = PhoneFinder()
    @ObservationIgnored private let path = NWPathMonitor()
    @ObservationIgnored private var network: String?
    /// Until then, look every couple of seconds.
    @ObservationIgnored private var eagerUntil = Date().addingTimeInterval(120)
    /// Phones you disconnected yourself: left alone until you connect them or plug them in.
    @ObservationIgnored private var dismissed: Set<String> = []
    @ObservationIgnored private var busy: Set<String> = []
    /// When each plugged-in phone's Wi‑Fi may be got ready (again). Never, once it has worked.
    @ObservationIgnored private var prepareAfter: [String: Date] = [:]
    @ObservationIgnored private var watched: Set<String> = []
    /// When a phone's silent cable may be restarted (again), and how often it has been.
    @ObservationIgnored private var wakeAfter: [String: Date] = [:]
    @ObservationIgnored private var wakes: [String: Int] = [:]
    @ObservationIgnored private var silences: [String: Int] = [:]
    @ObservationIgnored private var misses: [String: Int] = [:]
    /// Asking a phone's ports takes a while, so it's done at once and then less and less often.
    @ObservationIgnored private var sweepAfter: [String: Date] = [:]
    @ObservationIgnored private var sweepWait: [String: Double] = [:]
    @ObservationIgnored private var stirAfter: [String: Date] = [:]

    // MARK: Lifecycle

    func start(adb newADB: ADB?, devices: DeviceManager) {
        guard !Demo.isOn else { return }
        adb = newADB
        self.devices = devices
        guard newADB != nil, loop == nil else { return }
        finder.onChange = { [weak self] in
            guard let self else { return }
            isNetworkDenied = finder.isDenied
            lookNow()
        }
        finder.start()
        path.pathUpdateHandler = { [weak self] path in
            let now = path.status == .satisfied ? path.availableInterfaces.map(\.name).joined(separator: ",") + "\(path.gateways)" : "none"
            MainActor.assumeIsolated { self?.networkChanged(now) }
        }
        path.start(queue: .main)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                ConnectionLog.note("the Mac woke up")
                self?.finder.restart()
                self?.lookNow()
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookNow() }
        }
        ConnectionLog.note("looking for \(phones.isEmpty ? "phones" : phones.map(\.name).joined(separator: ", "))")
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                guard let self else { return }
                let seconds = self.interval
                let pause = Task<Void, Never> { try? await Task.sleep(for: .seconds(seconds)) }
                self.nap = pause
                await pause.value
            }
        }
    }

    private var interval: Double {
        let missing = phones.contains { $0.connectsAutomatically && status[$0.id] != .connected && status[$0.id] != .paused }
        guard missing else { return 8 }
        return eagerUntil > Date() ? 2 : 5
    }

    /// Something changed, or you asked: look again now, and often for a while.
    func lookNow() {
        eagerUntil = Date().addingTimeInterval(120)
        sweepWait.removeAll()
        for (id, date) in sweepAfter { sweepAfter[id] = min(date, Date().addingTimeInterval(8)) }
        nap?.cancel()
    }

    private func networkChanged(_ now: String) {
        defer { network = now }
        guard let network, network != now else { return }
        ConnectionLog.note("the Mac's network changed")
        finder.restart()
        lookNow()
    }

    // MARK: Saved phones

    /// The set of connected phones changed: remember them, and look after their Wi‑Fi.
    func devicesChanged() {
        guard !Demo.isOn, let devices, let adb else { return }
        // Only once it has said everything about itself.
        for device in devices.devices where device.info.sdk > 0 { remember(device) }
        let present = Set(devices.devices.map(\.id)), plugged = Set(devices.devices.filter(\.isUSB).map(\.id))
        prepareAfter = prepareAfter.filter { plugged.contains($0.key) }
        watched.formIntersection(present)
        // Plugging a phone in means you want it.
        dismissed.subtract(plugged)
        for device in devices.devices { tend(device, adb) }
        if phones.contains(where: { !present.contains($0.id) && status[$0.id] == .connected }) { lookNow() }
        for phone in phones where present.contains(phone.id) { set(.connected, phone.id) }
    }

    private func remember(_ device: Device) {
        var phone = phones.first { $0.id == device.id } ?? KnownPhone(id: device.id, info: device.info, lastConnected: Date())
        phone.info = device.info
        phone.lastConnected = Date()
        if let wifi = device.connections.first(where: { $0.kind == .wifi })?.serial, let (host, port) = Self.split(wifi) {
            phone.address = host
            phone.port = port
        } else if let ip = device.info.wifiIP {
            phone.address = ip
        }
        store(phone)
    }

    private func store(_ phone: KnownPhone) {
        var list = phones.filter { $0.id != phone.id }
        list.insert(phone, at: 0)
        // Dates alone aren't worth writing every few seconds.
        let same = phones.first { $0.id == phone.id }.map { old in
            old.info == phone.info && old.address == phone.address && old.port == phone.port && old.mac == phone.mac && old.connectsAutomatically == phone.connectsAutomatically
                && phones.first?.id == phone.id && phone.lastConnected.timeIntervalSince(old.lastConnected) < 60
        } ?? false
        guard !same else { return }
        phones = list
        KnownPhones.save(list)
    }

    func forget(_ phone: KnownPhone) {
        phones.removeAll { $0.id == phone.id }
        status[phone.id] = nil
        KnownPhones.save(phones)
        if let adb, let device = devices?.devices.first(where: { $0.id == phone.id }) {
            Task { for c in device.connections where c.kind == .wifi { await adb.disconnect(c.serial) } }
        }
    }

    func setAutomatic(_ on: Bool, _ phone: KnownPhone) {
        guard let index = phones.firstIndex(where: { $0.id == phone.id }) else { return }
        phones[index].connectsAutomatically = on
        KnownPhones.save(phones)
        dismissed.remove(phone.id)
        lookNow()
    }

    /// Connect… on a saved phone.
    func connect(_ phone: KnownPhone) {
        dismissed.remove(phone.id)
        set(.connecting, phone.id)
        Task { await find(phone, asked: true) }
    }

    /// You disconnected it, so don't bring it straight back.
    func disconnect(_ device: Device) {
        guard let adb else { return }
        dismissed.insert(device.id)
        Task {
            for c in device.connections where c.kind == .wifi { await adb.disconnect(c.serial) }
            await devices?.pollNow()
            if devices?.devices.contains(where: { $0.id == device.id }) != true { set(.paused, device.id) }
        }
    }

    private func set(_ new: Status, _ id: String) {
        if status[id] != new { status[id] = new }
    }

    // MARK: Looking

    private func look() async {
        // Each on its own, so one that takes long doesn't hold up another.
        for phone in phones { Task { await find(phone) } }
    }

    private func find(_ phone: KnownPhone, asked: Bool = false) async {
        guard let adb, let devices, busy.insert(phone.id).inserted else { return }
        defer { busy.remove(phone.id) }

        if let device = devices.devices.first(where: { $0.id == phone.id }) {
            set(.connected, phone.id)
            if let wifi = device.connections.first(where: { $0.kind == .wifi }) { await check(phone, wifi.serial, adb) } else { tend(device, adb) }
            if !device.isUSB { await wakeCable(device, adb) }
            return
        }
        if !asked, dismissed.contains(phone.id) || !phone.connectsAutomatically { set(.paused, phone.id); return }

        // Where it says it is, then where it was.
        var answered = false
        for service in finder.services(for: phone.id) {
            let reply = await Probe.check(service.endpoint, timeout: 3)
            if reply.answer == .open, let host = reply.host, let port = reply.port, await join(phone, host, port, adb, devices) { return }
            if reply.answer == .refused { answered = true }
        }
        if let host = phone.address {
            for port in Set([phone.port, 5555].compactMap { $0 }) {
                switch await Probe.check(host, port) {
                case .open: if await join(phone, host, port, adb, devices) { return }; answered = true
                case .refused: answered = true
                case .silent: break
                }
            }
        }

        // Not there. It may have a new address, or Android a new port.
        let place = await locate(phone)
        if let host = place ?? (answered ? phone.address : nil) {
            misses[phone.id] = 0
            if host != phone.address, var moved = phones.first(where: { $0.id == phone.id }) {
                ConnectionLog.note("\(phone.name) has a new address, \(host)")
                moved.address = host
                store(moved)
            }
            guard status[phone.id] != .needsPairing || asked else { return }
            if asked { sweepAfter[phone.id] = nil }
            guard sweepAfter[phone.id] ?? .distantPast < Date() else { return }
            if status[phone.id] != .debuggingOff { set(.locating, phone.id) }
            ConnectionLog.note("\(phone.name) is on the network, looking for its connection")
            let port = await PortFinder.find(host)
            let wait = min(300, (sweepWait[phone.id] ?? 10) * 2)
            sweepWait[phone.id] = wait
            sweepAfter[phone.id] = Date().addingTimeInterval(wait)
            // It may have turned up by itself in the meantime.
            if devices.devices.contains(where: { $0.id == phone.id }) { set(.connected, phone.id); return }
            if let port {
                ConnectionLog.note("\(phone.name): found it at \(host):\(port)")
                if await join(phone, host, port, adb, devices) { return }
            } else {
                set(.debuggingOff, phone.id)
                ConnectionLog.note("\(phone.name) is on the network, but Wireless debugging is off")
            }
            return
        }

        // A phone's Wi‑Fi dozes, so one silence says little.
        misses[phone.id, default: 0] += 1
        if misses[phone.id, default: 0] >= 3 || status[phone.id] == nil || status[phone.id] == .paused || status[phone.id] == .connected {
            set(.searching, phone.id)
        }
    }

    /// The phone's address now, going by its hardware address.
    private func locate(_ phone: KnownPhone) async -> String? {
        guard let mac = phone.mac else { return nil }
        if let host = await Neighbors.address(of: mac) { return host }
        guard let last = phone.address, stirAfter[phone.id] ?? .distantPast < Date() else { return nil }
        stirAfter[phone.id] = Date().addingTimeInterval(eagerUntil > Date() ? 10 : 30)
        await Neighbors.stir(around: last)
        return await Neighbors.address(of: mac)
    }

    private func join(_ phone: KnownPhone, _ host: String, _ port: UInt16, _ adb: ADB, _ devices: DeviceManager) async -> Bool {
        let serial = "\(host):\(port)"
        set(.connecting, phone.id)
        do {
            do {
                try await adb.connect(serial, timeout: 8)
            } catch {
                // The app has just reached this very address, so it's adb that can't.
                guard error.localizedDescription.lowercased().contains("no route to host"), await devices.adoptServer() else { throw error }
                try? await Task.sleep(for: .milliseconds(700))
                try await adb.connect(serial, timeout: 8)
            }
        } catch {
            ConnectionLog.note("\(phone.name): \(serial) didn't connect: \(error.localizedDescription)")
            if error.localizedDescription.lowercased().contains("authenticate") { set(.needsPairing, phone.id) }
            return false
        }
        // adb says "connected" before the phone has agreed, and an address can belong to a
        // different phone by now.
        for _ in 0..<8 {
            await devices.pollNow()
            if devices.devices.contains(where: { $0.id == phone.id }) { return true }
            if devices.pending.contains(where: { $0.serial == serial && $0.state == .unauthorized }) { set(.needsPairing, phone.id); return false }
            try? await Task.sleep(for: .milliseconds(400))
        }
        return devices.devices.contains { $0.id == phone.id }
    }

    /// Drops a Wi‑Fi connection that has stopped answering. Left alone, adb holds on to one for
    /// minutes, and everything sent to it hangs.
    private func check(_ phone: KnownPhone, _ serial: String, _ adb: ADB) async {
        if let (host, port) = Self.split(serial), await Probe.check(host, port) == .open {
            silences[serial] = 0
            return
        }
        guard await !adb.answers(serial) else { silences[serial] = 0; return }
        silences[serial, default: 0] += 1
        guard silences[serial, default: 0] >= 2 else { nap?.cancel(); return }
        silences[serial] = nil
        ConnectionLog.note("\(phone.name) stopped answering on \(serial)")
        await adb.disconnect(serial)
        await devices?.pollNow()
        lookNow()
    }

    /// The phone is here over Wi‑Fi, and a cable is in that carries no data.
    private func wakeCable(_ device: Device, _ adb: ADB) async {
        guard USBDetector.silentCable() == .idle else { wakes[device.id] = nil; wakeAfter[device.id] = nil; return }
        // A cable that was just plugged in needs a moment to come up by itself.
        guard let after = wakeAfter[device.id] else { wakeAfter[device.id] = Date().addingTimeInterval(5); return }
        guard after < Date(), wakes[device.id, default: 0] < 3 else { return }
        wakeAfter[device.id] = Date().addingTimeInterval(30)
        wakes[device.id, default: 0] += 1
        guard await adb.wakeCable(device.serial) else { return }
        ConnectionLog.note("\(device.name): the cable carried no data, restarted USB on the phone")
        for _ in 0..<6 {
            try? await Task.sleep(for: .seconds(1))
            await devices?.pollNow()
        }
    }

    private static func split(_ serial: String) -> (String, UInt16)? {
        let parts = serial.split(separator: ":")
        guard parts.count == 2, let port = UInt16(parts[1]) else { return nil }
        return (String(parts[0]), port)
    }

    // MARK: Staying reachable

    /// Looks after a connected phone: gets its Wi‑Fi ready while it's plugged in, and leaves the
    /// watcher on it.
    private func tend(_ device: Device, _ adb: ADB) {
        guard phones.first(where: { $0.id == device.id })?.connectsAutomatically == true, device.info.sdk >= 30 else { return }
        if device.isUSB, !device.isWireless, prepareAfter[device.id] ?? .distantPast < Date() {
            prepareAfter[device.id] = Date().addingTimeInterval(30)
            Task { await prepare(device, adb) }
        }
        if watched.insert(device.id).inserted {
            Task {
                await placeWatcher(device.serial, adb)
                await learnPlace(device, adb)
            }
        }
    }

    private func prepare(_ device: Device, _ adb: ADB) async {
        guard let place = await adb.wirelessDebugging(device.serial) else {
            ConnectionLog.note("\(device.name): no Wi‑Fi connection to get ready")
            return
        }
        guard var phone = phones.first(where: { $0.id == device.id }) else { return }
        phone.address = place.address
        phone.mac = place.mac ?? phone.mac
        store(phone)
        let host = place.address, ports = place.ports
        let port = await Task.detached { ports.first { PortFinder.isADB(host, $0) } }.value
        guard let port else {
            ConnectionLog.note("\(device.name): this Mac can't reach it over Wi‑Fi (a different network?)")
            return
        }
        phone.port = port
        store(phone)
        let serial = "\(host):\(port)"
        do {
            try await adb.connect(serial, timeout: 8)
            prepareAfter[device.id] = .distantFuture
            devices?.note(serial, is: device.id)
            await devices?.pollNow()
        } catch {
            ConnectionLog.note("\(device.name): Wi‑Fi isn't ready: \(error.localizedDescription)")
        }
    }

    /// Learns a phone's hardware address once it's connected over Wi‑Fi.
    private func learnPlace(_ device: Device, _ adb: ADB) async {
        guard let out = try? await adb.shell(device.serial, "cmd wifi status 2>/dev/null | grep -o 'MAC: [0-9a-fA-F:]*' | head -1", timeout: 8),
              let mac = out.firstMatch(#"MAC: ([0-9a-fA-F:]{11,17})"#)?.first,
              var phone = phones.first(where: { $0.id == device.id }), phone.mac != mac else { return }
        phone.mac = mac
        store(phone)
    }

    /// Android turns Wireless debugging off when the phone leaves Wi‑Fi. The watcher turns it back
    /// on when the phone rejoins, and only then, so turning it off by hand still works. It runs
    /// until the phone restarts, and Android still asks before using it on a new network.
    private func placeWatcher(_ serial: String, _ adb: ADB) async {
        _ = try? await adb.shell(serial, staysReachable ? Self.watcherStart : Self.watcherStop, timeout: 10)
    }

    /// Raise this when the script changes, so phones running an older one get the new one.
    private static let watcherVersion = 3

    /// Ends every watcher, whichever version.
    private static let watcherStop = "for p in $(ps -A -o PID,ARGS | awk '$2==\"sh\" && $3 ~ /^.data.local.tmp.holo-watch/ {print $1}'); do kill $p 2>/dev/null; done; rm -f /data/local/tmp/holo-watch*; true"

    private static let watcherStart = """
    if ps -A -o ARGS | grep -q '^sh /data/local/tmp/holo-watch-\(watcherVersion).sh'; then exit 0; fi
    \(watcherStop)
    cd /data/local/tmp
    cat > holo-watch-\(watcherVersion).sh <<'WATCH'
    was=up
    while :; do
      sleep 5
      case "$(ip -f inet addr show wlan0 2>/dev/null)" in *inet*) now=up;; *) now=down;; esac
      if [ $now = up ] && [ $was = down ]; then
        for i in 1 2 3 4 5; do
          sleep 3
          [ "$(settings get global adb_wifi_enabled)" = 1 ] && break
          settings put global adb_wifi_enabled 1
        done
      fi
      was=$now
    done
    WATCH
    nohup setsid sh /data/local/tmp/holo-watch-\(watcherVersion).sh >/dev/null 2>&1 </dev/null &
    """
}
