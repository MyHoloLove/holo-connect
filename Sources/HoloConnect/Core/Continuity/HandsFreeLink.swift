import Foundation
@preconcurrency import IOBluetooth
import Observation

/// Talk on phone calls from the Mac. holo.connect connects to the phone over Bluetooth as a
/// hands-free device (the same profile a car kit or headset uses), so call audio flows
/// both ways through the Mac's microphone and speakers, like Link to Windows.
@MainActor @Observable
final class HandsFreeLink: NSObject {
    enum Status: Equatable {
        case off              // the user turned the feature off
        case bluetoothOff     // the Mac's Bluetooth is off
        case notPaired        // the phone isn't paired with this Mac
        case connecting
        case connected
        case unavailable(String)
    }

    private(set) var status: Status = .off {
        didSet { if status != oldValue { HandsFreeLog.write("status: \(status)") } }
    }
    /// Call audio is currently on the Mac (the Bluetooth voice link is open).
    private(set) var audioOnMac = false {
        didSet { if audioOnMac != oldValue { HandsFreeLog.write("call audio on Mac: \(audioOnMac)") } }
    }
    private(set) var signal: Int?
    private(set) var battery: Int?
    private(set) var incomingNumber: String?
    private(set) var callActive = false {
        didSet {
            guard callActive != oldValue else { return }
            HandsFreeLog.write("call active: \(callActive)")
            onCallChange?()
        }
    }
    /// 0 = none, 1 = incoming, 2 = dialing, 3 = ringing at the other end.
    private(set) var callSetup = 0 {
        didSet { if callSetup != oldValue { onCallChange?() } }
    }
    /// Called when the phone reports a call starting, ringing, being answered or ending.
    @ObservationIgnored var onCallChange: (() -> Void)?

    var enabled = UserDefaults.standard.object(forKey: "continuity.handsfree") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "continuity.handsfree")
            enabled ? reconnect() : disconnect(status: .off)
        }
    }

    var micMuted = false {
        didSet { device?.isInputMuted = micMuted }
    }

    var isReady: Bool { status == .connected }

    @ObservationIgnored private var device: IOBluetoothHandsFreeDevice?
    @ObservationIgnored private var address: String?
    @ObservationIgnored private var name: String?
    @ObservationIgnored private var retry: Timer?
    /// Gives up on a connection attempt that never reports back, so it can be retried.
    @ObservationIgnored private var connectTimeout: Timer?
    @ObservationIgnored private var lookingUpServices = false

    /// The phone's Hands-Free Audio Gateway service (0x111F).
    private static let gatewayUUID: IOBluetoothSDPUUID = IOBluetoothSDPUUID(uuid16: 0x111F)

    // MARK: Lifecycle

    /// Starts (or keeps) a hands-free link to the phone with this Bluetooth address / name.
    func start(address: String?, name: String?) {
        let normalized = address?.uppercased().replacingOccurrences(of: ":", with: "-")
        if normalized == self.address, device != nil || status == .connecting { return }
        self.address = normalized
        self.name = name
        reconnect()
        retry?.invalidate()
        retry = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.enabled, self.status != .connected, self.status != .connecting else { return }
                self.reconnect()
            }
        }
    }

    func stop() {
        retry?.invalidate()
        retry = nil
        disconnect(status: .off)
        address = nil
    }

    func reconnect() {
        guard enabled else { status = .off; return }
        guard IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON else {
            disconnect(status: .bluetoothOff)
            return
        }
        guard let phone = findPairedPhone() else {
            disconnect(status: .notPaired)
            return
        }
        if let device, device.device?.addressString == phone.addressString, device.isConnected {
            status = .connected
            return
        }
        // The phone's hands-free channel comes from the Mac's stored service records. Right after
        // pairing those can be missing (macOS stores them only once a device is paired), so look
        // the service up first if needed.
        guard let channel = Self.gatewayChannel(of: phone) else {
            lookUpServices(on: phone)
            return
        }
        device?.disconnect()
        // On current macOS, IOBluetooth misreads the hands-free gateway's channel (e.g. channel 3
        // comes back as 1), so IOBluetoothHandsFreeDevice dials a channel that doesn't exist and
        // never reports back. Point its channel request at the one the record actually holds.
        var reported: BluetoothRFCOMMChannelID = 0
        if let record = phone.getServiceRecord(for: Self.gatewayUUID),
           record.getRFCOMMChannelID(&reported) == kIOReturnSuccess, reported != channel,
           let address = phone.addressString {
            HandsFreeLog.write("connecting (hands-free channel \(channel); IOBluetooth reads \(reported), correcting)")
            RFCOMMChannelFix.redirect(address: address, from: reported, to: channel)
        } else {
            HandsFreeLog.write("connecting (hands-free channel \(channel))")
            RFCOMMChannelFix.clear()
        }
        let link = IOBluetoothHandsFreeDevice(device: phone, delegate: self)
        // Advertise what a good headset supports, so the phone sends caller ID and call status.
        // Bits from IOBluetoothHandsFreeDeviceFeatures: EC/NR (1<<0), three-way calling (1<<1),
        // caller ID (1<<2), remote volume (1<<4), enhanced call status (1<<5).
        link?.supportedFeatures = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 4) | (1 << 5)
        device = link
        status = .connecting
        link?.connect()
        armConnectTimeout()
    }

    /// The hands-free gateway's RFCOMM channel, read from the record's protocol list
    /// ({ L2CAP }, { RFCOMM, channel }) rather than IOBluetooth's getRFCOMMChannelID.
    private static func gatewayChannel(of phone: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        guard let record = phone.getServiceRecord(for: gatewayUUID) else { return nil }
        if let channel = RFCOMMChannelFix.channel(in: record) { return channel }
        var channel: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channel) == kIOReturnSuccess, channel != 0 else { return nil }
        return channel
    }

    private func lookUpServices(on phone: IOBluetoothDevice) {
        status = .connecting
        guard !lookingUpServices else { return }
        lookingUpServices = true
        HandsFreeLog.write("looking up the phone's hands-free service")
        let result = phone.performSDPQuery(self, uuids: [Self.gatewayUUID])
        if result != kIOReturnSuccess {
            lookingUpServices = false
            status = .unavailable("Couldn’t reach your phone over Bluetooth (error \(result)). Retrying…")
            return
        }
        armConnectTimeout()
    }

    /// Called by IOBluetooth when the service lookup finishes.
    @objc(sdpQueryComplete:status:)
    nonisolated func sdpQueryComplete(_ phone: IOBluetoothDevice!, status result: IOReturn) {
        DispatchQueue.main.async { [self] in
            lookingUpServices = false
            guard enabled, status == .connecting else { return }
            if let phone, Self.gatewayChannel(of: phone) != nil {
                reconnect()
            } else {
                HandsFreeLog.write("hands-free service not found (lookup result \(result))")
                connectTimeout?.invalidate()
                status = .unavailable(result == kIOReturnSuccess
                    ? "Your phone isn’t offering hands-free calling right now. Check that its Bluetooth is on."
                    : "Couldn’t reach your phone over Bluetooth. Keep it unlocked and nearby. Retrying…")
            }
        }
    }

    private func armConnectTimeout() {
        connectTimeout?.invalidate()
        connectTimeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.status == .connecting else { return }
                HandsFreeLog.write("connect timed out")
                self.lookingUpServices = false
                // The retry timer picks it up again from here.
                self.disconnect(status: .unavailable("Couldn’t connect to your phone for calls. Keep it unlocked and nearby. Retrying…"))
            }
        }
    }

    private func disconnect(status newStatus: Status) {
        connectTimeout?.invalidate()
        RFCOMMChannelFix.clear()
        device?.disconnect()
        device = nil
        audioOnMac = false
        callActive = false
        callSetup = 0
        status = newStatus
    }

    private func findPairedPhone() -> IOBluetoothDevice? {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        if let address,
           let match = paired.first(where: { $0.addressString?.uppercased().replacingOccurrences(of: ":", with: "-") == address }) {
            return match
        }
        if let name, let match = paired.first(where: { $0.name == name }) { return match }
        return nil
    }

    // MARK: Call control

    /// Answers with the audio on the Mac.
    func answer() { device?.acceptCall() }
    func end() { device?.endCall() }
    func dial(_ number: String) { device?.dialNumber(number) }
    func sendDTMF(_ digit: String) { device?.sendDTMF(digit) }

    func moveAudioToMac() { device?.transferAudioToComputer() }
    func moveAudioToPhone() { device?.transferAudioToPhone() }
}

// MARK: - Bluetooth callbacks (delivered on the main thread)

extension HandsFreeLink: IOBluetoothHandsFreeDeviceDelegate {
    @objc(handsFree:connected:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, connected status: NSNumber!) {
        MainActor.assumeIsolated {
            self.connectTimeout?.invalidate()
            RFCOMMChannelFix.clear()
            HandsFreeLog.write("hands-free link result: \(status?.intValue ?? -1)")
            if status?.intValue == 0 {
                self.status = .connected
            } else {
                self.device = nil
                self.status = .unavailable("Your phone didn’t accept the connection (error \(status?.intValue ?? -1)).")
            }
        }
    }

    @objc(handsFree:disconnected:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, disconnected status: NSNumber!) {
        MainActor.assumeIsolated {
            self.device = nil
            self.audioOnMac = false
            self.callActive = false
            self.callSetup = 0
            if self.enabled { self.status = .connecting; self.reconnect() }
        }
    }

    @objc(handsFree:scoConnectionOpened:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, scoConnectionOpened status: NSNumber!) {
        MainActor.assumeIsolated {
            self.audioOnMac = status?.intValue == 0
            if self.audioOnMac { self.micMuted = false }
        }
    }

    @objc(handsFree:scoConnectionClosed:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFree!, scoConnectionClosed status: NSNumber!) {
        MainActor.assumeIsolated { self.audioOnMac = false }
    }

    @objc(handsFree:isCallActive:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFreeDevice!, isCallActive: NSNumber!) {
        MainActor.assumeIsolated {
            self.callActive = isCallActive?.boolValue ?? false
            if !self.callActive, self.callSetup == 0 { self.incomingNumber = nil }
        }
    }

    @objc(handsFree:callSetupMode:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFreeDevice!, callSetupMode: NSNumber!) {
        MainActor.assumeIsolated {
            self.callSetup = callSetupMode?.intValue ?? 0
            if self.callSetup == 0, !self.callActive { self.incomingNumber = nil }
        }
    }

    @objc(handsFree:incomingCallFrom:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFreeDevice!, incomingCallFrom number: String!) {
        MainActor.assumeIsolated { self.incomingNumber = number }
    }

    @objc(handsFree:signalStrength:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFreeDevice!, signalStrength: NSNumber!) {
        MainActor.assumeIsolated { self.signal = signalStrength?.intValue }
    }

    @objc(handsFree:batteryCharge:)
    nonisolated func handsFree(_ device: IOBluetoothHandsFreeDevice!, batteryCharge: NSNumber!) {
        MainActor.assumeIsolated { self.battery = batteryCharge?.intValue }
    }
}

/// Status changes only (no numbers or call contents), for diagnosing the Bluetooth link.
enum HandsFreeLog {
    private static let url: URL = {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Logs/holo.connect", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        return logs.appendingPathComponent("handsfree.log")
    }()

    static func write(_ message: String) {
        let line = "\(Date().formatted(date: .omitted, time: .standard))  \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
