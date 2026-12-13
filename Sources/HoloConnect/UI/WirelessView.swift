import SwiftUI

struct WirelessView: View {
    @Environment(AppModel.self) private var model
    let device: Device?

    @State private var pairAddress = ""
    @State private var pairCode = ""
    @State private var connectAddress = ""

    private var pairing: WirelessPairing { model.pairing }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Go Wireless").font(.system(size: 32, weight: .bold))
                    Text("Use your phone without a cable. Your phone and Mac need to be on the same Wi‑Fi network.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 16) {
                    qrCard.frame(width: 340)
                    VStack(spacing: 16) {
                        if let device { currentDeviceCard(device) }
                        codeCard
                        connectCard
                        if !pairing.nearby.isEmpty { nearbyCard }
                    }
                }
                if let message = pairing.message {
                    HStack(spacing: 8) {
                        Image(systemName: message.hasPrefix("Connected") ? "checkmark.circle.fill" : "info.circle.fill")
                            .foregroundStyle(message.hasPrefix("Connected") ? Color.green : Color.secondary)
                        Text(message)
                    }
                    .font(.callout)
                    .transition(.opacity)
                }
            }
            .padding(32)
            .frame(maxWidth: 960)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Wireless")
        .task {
            if let adb = model.adb, pairing.phase == .idle || isFinished {
                pairing.beginQRPairing(adb: adb)
            }
        }
        .onDisappear { pairing.stop() }
    }

    private var isFinished: Bool {
        switch pairing.phase {
        case .connected, .failed: true
        default: false
        }
    }

    // MARK: QR

    private var qrCard: some View {
        VStack(spacing: 18) {
            HStack {
                IconBadge(symbol: "qrcode", color: .blue, size: 30)
                Text("Pair with QR Code").font(.headline)
                Spacer()
            }
            ZStack {
                QRCodeView(text: pairing.qrPayload)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white))
                    .opacity(pairing.serviceName.isEmpty ? 0 : 1)
                    .blur(radius: isFinished ? 6 : 0)
                if case .connected = pairing.phase {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.white, .green)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 230, height: 230)
            .animation(.spring(response: 0.4), value: pairing.phase)

            phaseStatus

            VStack(alignment: .leading, spacing: 8) {
                StepLine(number: 1, text: "On your phone, open **Settings › Developer options › Wireless debugging** and turn it on.")
                StepLine(number: 2, text: "Tap **Pair device with QR code**.")
                StepLine(number: 3, text: "Scan this code. holo.connect connects automatically.")
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("New Code") {
                if let adb = model.adb { pairing.beginQRPairing(adb: adb) }
            }
            .buttonStyle(.link)
        }
        .card(20)
    }

    @ViewBuilder
    private var phaseStatus: some View {
        HStack(spacing: 8) {
            switch pairing.phase {
            case .idle:
                Text("Preparing…").foregroundStyle(.secondary)
            case .waitingForScan:
                ProgressView().controlSize(.small)
                Text("Waiting for your phone…").foregroundStyle(.secondary)
            case .pairing:
                ProgressView().controlSize(.small)
                Text("Pairing…")
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Connecting…")
            case .connected:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Connected").fontWeight(.semibold)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).lineLimit(3)
            }
        }
        .font(.callout)
        .multilineTextAlignment(.center)
        .frame(minHeight: 22)
    }

    // MARK: Other methods

    private func currentDeviceCard(_ device: Device) -> some View {
        HStack(spacing: 14) {
            IconBadge(symbol: device.isWireless ? "wifi" : "cable.connector", color: device.isWireless ? .green : .blue, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                if device.isWireless && !device.isUSB {
                    Text("\(device.name) is on Wi‑Fi").font(.headline)
                    Text(device.serial).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Switch \(device.name) to Wi‑Fi").font(.headline)
                    Text("Keep working after you unplug the cable. Works on any Android version.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if device.isWireless {
                Button("Disconnect") {
                    if let adb = model.adb { pairing.disconnectWireless(device, adb: adb) }
                }
                .glassStyle()
            }
            if device.isUSB && !device.isWireless {
                Button {
                    if let adb = model.adb { pairing.switchToWiFi(device, adb: adb) }
                } label: {
                    if pairing.isBusy { ProgressView().controlSize(.small) } else { Text("Switch") }
                }
                .prominentStyle()
                .disabled(pairing.isBusy || device.info.wifiIP == nil)
                .help(device.info.wifiIP == nil ? "Connect your phone to Wi‑Fi first" : "Connect over Wi‑Fi at \(device.info.wifiIP!)")
            }
        }
        .card()
    }

    private var codeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "number", color: .purple, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Pair with Code").font(.headline)
                    Text("Wireless debugging › Pair device with pairing code").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                TextField("IP address & port", text: $pairAddress, prompt: Text("192.168.1.20:37155"))
                TextField("Code", text: $pairCode, prompt: Text("123456"))
                    .frame(width: 90)
                Button("Pair") {
                    if let adb = model.adb { pairing.pair(address: pairAddress, code: pairCode, adb: adb) }
                }
                .disabled(pairAddress.isEmpty || pairCode.isEmpty || pairing.isBusy)
                .glassStyle()
            }
            .textFieldStyle(.roundedBorder)
        }
        .card()
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "network", color: .teal, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Connect to Address").font(.headline)
                    Text("For a phone that’s already paired").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                TextField("IP address", text: $connectAddress, prompt: Text("192.168.1.20:5555"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(connect)
                Button("Connect", action: connect)
                    .disabled(connectAddress.isEmpty || pairing.isBusy)
                    .glassStyle()
            }
        }
        .card()
    }

    private var nearbyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nearby Phones").font(.headline)
            ForEach(pairing.nearby) { service in
                HStack {
                    Image(systemName: "smartphone").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(service.name).lineLimit(1)
                        Text(service.address).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Connect") {
                        if let adb = model.adb { pairing.connect(address: service.address, adb: adb) }
                    }
                    .glassStyle()
                }
            }
        }
        .card()
    }

    private func connect() {
        if let adb = model.adb { pairing.connect(address: connectAddress, adb: adb) }
    }
}

struct StepLine: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
