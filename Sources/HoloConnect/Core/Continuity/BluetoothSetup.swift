import AppKit
import CoreBluetooth
import Foundation
import IOBluetooth
import Observation

// Public in IOBluetooth.framework (exported, used by tools like blueutil) but not in its headers.
@_silgen_name("IOBluetoothPreferenceSetControllerPowerState")
private func IOBluetoothPreferenceSetControllerPowerState(_ state: Int32)

/// Everything needed to talk on calls from the Mac, set up from inside holo.connect:
/// Bluetooth on (Mac and phone), permission, pairing, and the hands-free connection.
@MainActor @Observable
final class BluetoothSetup: NSObject {
    enum Permission: Equatable { case allowed, denied, notDetermined }

    enum PairPhase: Equatable {
        case idle
        case starting
        /// Numeric comparison: both devices show this code.
        case confirm(code: String)
        case waitingForPhone
        case failed(String)
    }

    private(set) var macBluetoothOn = false
    private(set) var permission: Permission = .notDetermined
    private(set) var phoneBluetoothOn: Bool?
    private(set) var paired = false
    private(set) var pairPhase: PairPhase = .idle
    private(set) var turningOnMac = false
    private(set) var turningOnPhone = false

    /// Called after a successful pairing (to connect for calls right away).
    @ObservationIgnored var onPaired: (() -> Void)?
    @ObservationIgnored private var pairing: IOBluetoothDevicePair?

    var isPairing: Bool {
        switch pairPhase {
        case .starting, .confirm, .waitingForPhone: true
        default: false
        }
    }

    // MARK: Status

    func refresh(address: String?, adb: ADB?, serial: String?) async {
        permission = switch CBManager.authorization {
        case .allowedAlways: .allowed
        case .denied, .restricted: .denied
        default: .notDetermined
        }
        // The first Bluetooth call asks the user for permission (that's part of setup).
        if permission != .denied {
            macBluetoothOn = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
            permission = switch CBManager.authorization {
            case .allowedAlways: .allowed
            case .denied, .restricted: .denied
            default: .notDetermined
            }
        }
        if let address, macBluetoothOn {
            paired = IOBluetoothDevice(addressString: address)?.isPaired() ?? false
        }
        if let adb, let serial,
           let out = try? await adb.shell(serial, "settings get global bluetooth_on", timeout: 8) {
            phoneBluetoothOn = out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        }
    }

    // MARK: Actions

    func turnOnMacBluetooth() {
        turningOnMac = true
        IOBluetoothPreferenceSetControllerPowerState(1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self else { return }
            self.turningOnMac = false
            self.macBluetoothOn = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
            if !self.macBluetoothOn { Self.openBluetoothSettings() }
        }
    }

    func turnOnPhoneBluetooth(adb: ADB, serial: String) async {
        turningOnPhone = true
        _ = try? await adb.shell(serial, "cmd bluetooth_manager enable 2>/dev/null || svc bluetooth enable", timeout: 15)
        try? await Task.sleep(for: .seconds(2))
        if let out = try? await adb.shell(serial, "settings get global bluetooth_on", timeout: 8) {
            phoneBluetoothOn = out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
        }
        turningOnPhone = false
    }

    /// Pairs the phone directly by its Bluetooth address. The phone's Bluetooth settings are
    /// opened first so its "Pair with this Mac?" prompt appears on screen, not as a notification.
    func pair(address: String, adb: ADB?, serial: String?) {
        guard !isPairing else { return }
        guard let device = IOBluetoothDevice(addressString: address) else {
            pairPhase = .failed("Couldn’t find your phone’s Bluetooth.")
            return
        }
        if let adb, let serial {
            Task { _ = try? await adb.shell(serial, "am start -a android.settings.BLUETOOTH_SETTINGS", timeout: 10) }
        }
        PairingAgentBridge.install()
        PairingAgentBridge.clear()
        HandsFreeLog.write("pairing: started")
        let pairing = IOBluetoothDevicePair(device: device)
        pairing?.delegate = self
        self.pairing = pairing
        pairPhase = .starting
        let result = pairing?.start() ?? kIOReturnError
        if result != kIOReturnSuccess {
            self.pairing = nil
            pairPhase = .failed("Pairing couldn’t start (error \(result)). Make sure Bluetooth is on for both devices.")
        }
    }

    /// The user checked that both devices show the same code.
    func confirmCode() {
        // Current macOS takes the answer through CoreBluetooth's pairing agent; older macOS
        // through IOBluetooth (a no-op where the agent is used, so it's safe to send both).
        var shown: UInt32?
        if case .confirm(let code) = pairPhase { shown = UInt32(code) }
        PairingAgentBridge.respond(accept: true, shownCode: shown)
        pairing?.replyUserConfirmation(true)
        pairPhase = .waitingForPhone
    }

    func cancelPairing() {
        if case .confirm = pairPhase {
            PairingAgentBridge.respond(accept: false)
            pairing?.replyUserConfirmation(false)
        }
        PairingAgentBridge.clear()
        HandsFreeLog.write("pairing: cancelled")
        pairing?.stop()
        pairing = nil
        pairPhase = .idle
    }

    func dismissFailure() {
        if case .failed = pairPhase { pairPhase = .idle }
    }

    static func openBluetoothSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension")!)
    }

    static func openBluetoothPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
    }
}

// MARK: - Pairing callbacks (main thread)

extension BluetoothSetup: IOBluetoothDevicePairDelegate {
    @objc(devicePairingConnecting:)
    nonisolated func devicePairingConnecting(_ sender: Any!) {
        MainActor.assumeIsolated { if self.pairPhase == .idle { self.pairPhase = .starting } }
    }

    @objc(devicePairingUserConfirmationRequest:numericValue:)
    nonisolated func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        MainActor.assumeIsolated { self.pairPhase = .confirm(code: String(format: "%06u", numericValue)) }
    }

    @objc(devicePairingUserPasskeyNotification:passkey:)
    nonisolated func devicePairingUserPasskeyNotification(_ sender: Any!, passkey: BluetoothPasskey) {
        MainActor.assumeIsolated { self.pairPhase = .confirm(code: String(format: "%06u", passkey)) }
    }

    @objc(devicePairingPINCodeRequest:)
    nonisolated func devicePairingPINCodeRequest(_ sender: Any!) {
        MainActor.assumeIsolated {
            PairingAgentBridge.respond(accept: false)
            self.pairing?.stop()
            self.pairing = nil
            self.pairPhase = .failed("Your phone asked for a PIN. Pair it from your Mac’s Bluetooth settings instead.")
        }
    }

    @objc(devicePairingFinished:error:)
    nonisolated func devicePairingFinished(_ sender: Any!, error: IOReturn) {
        MainActor.assumeIsolated {
            self.pairing = nil
            PairingAgentBridge.clear()
            HandsFreeLog.write("pairing: finished (\(error == kIOReturnSuccess ? "paired" : "error \(error)"))")
            if error == kIOReturnSuccess {
                self.paired = true
                self.pairPhase = .idle
                self.onPaired?()
            } else {
                self.pairPhase = .failed("Pairing didn’t finish. Try again, and click Pair on both devices within 30 seconds.")
            }
        }
    }
}
