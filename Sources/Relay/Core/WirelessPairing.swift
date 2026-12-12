import Foundation
import Observation

/// Wireless debugging: QR-code pairing (Android 11+), pairing codes,
/// direct connections, and one-click "switch this USB phone to Wi‑Fi".
@MainActor @Observable
final class WirelessPairing {
    enum Phase: Equatable {
        case idle
        case waitingForScan
        case pairing
        case connecting
        case connected(String)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var serviceName = ""
    private(set) var password = ""
    private(set) var nearby: [MDNSService] = []
    private(set) var isBusy = false
    var message: String?

    private var task: Task<Void, Never>?

    var qrPayload: String { "WIFI:T:ADB;S:\(serviceName);P:\(password);;" }

    func beginQRPairing(adb: ADB) {
        task?.cancel()
        serviceName = "relay-" + Self.random(6)
        password = Self.random(10)
        phase = .waitingForScan
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let services = await adb.mdnsServices()
                self.nearby = services.filter(\.isConnect)
                if self.phase == .waitingForScan,
                   let target = services.first(where: { $0.isPairing && $0.name == self.serviceName }) {
                    self.phase = .pairing
                    do {
                        try await adb.pair(target.address, code: self.password)
                        self.phase = .connecting
                        let address = try await self.connectAfterPairing(adb: adb, host: target.host)
                        self.phase = .connected(address)
                    } catch {
                        self.phase = .failed(error.localizedDescription)
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        if phase == .waitingForScan { phase = .idle }
    }

    /// After pairing, Android advertises a separate "connect" service. adb usually
    /// picks it up on its own; if not, connect to it explicitly.
    private func connectAfterPairing(adb: ADB, host: String) async throws -> String {
        for _ in 0..<12 {
            if let devices = try? await adb.listDevices(),
               let match = devices.first(where: { $0.state == .device && $0.isWireless && ($0.serial.hasPrefix(host + ":") || $0.serial.contains("_adb-tls-connect")) }) {
                return match.serial
            }
            if let service = await adb.mdnsServices().first(where: { $0.isConnect && $0.host == host }) {
                try? await adb.connect(service.address)
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw ShellError.failed("Paired, but couldn’t connect. Make sure Wireless debugging is still on.")
    }

    func pair(address: String, code: String, adb: ADB) {
        let address = address.trimmingCharacters(in: .whitespaces)
        let code = code.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty, !code.isEmpty else { return }
        run {
            try await adb.pair(address, code: code)
            let host = address.split(separator: ":").first.map(String.init) ?? address
            let connected = try await self.connectAfterPairing(adb: adb, host: host)
            return "Connected to \(connected)"
        }
    }

    func connect(address: String, adb: ADB) {
        var address = address.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty else { return }
        if !address.contains(":") { address += ":5555" }
        run {
            try await adb.connect(address)
            return "Connected to \(address)"
        }
    }

    /// Classic `adb tcpip` switch for a phone that's currently on USB.
    func switchToWiFi(_ device: Device, adb: ADB) {
        run {
            guard let ip = device.info.wifiIP else {
                throw ShellError.failed("Connect your phone to Wi‑Fi first.")
            }
            try await adb.enableTCPIP(device.serial)
            try await Task.sleep(for: .seconds(2))
            var lastError: Error?
            for _ in 0..<3 {
                do {
                    try await adb.connect("\(ip):5555")
                    return "Connected over Wi‑Fi. You can unplug the cable."
                } catch {
                    lastError = error
                    try await Task.sleep(for: .seconds(1))
                }
            }
            throw lastError ?? ShellError.failed("Couldn’t connect over Wi‑Fi.")
        }
    }

    func disconnectWireless(_ device: Device, adb: ADB) {
        run {
            for connection in device.connections where connection.kind == .wifi {
                await adb.disconnect(connection.serial)
            }
            return "Disconnected Wi‑Fi"
        }
    }

    private func run(_ work: @escaping () async throws -> String) {
        isBusy = true
        message = nil
        Task {
            do {
                message = try await work()
            } catch {
                message = error.localizedDescription
            }
            isBusy = false
        }
    }

    private static func random(_ length: Int) -> String {
        let chars = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}
