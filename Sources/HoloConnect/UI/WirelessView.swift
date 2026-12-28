import SwiftUI

struct WirelessView: View {
    @Environment(AppModel.self) private var model
    let device: Device?

    @State private var pairAddress = ""
    @State private var pairCode = ""
    @State private var connectAddress = ""

    private var pairing: WirelessPairing { model.pairing }

    var body: some View {
        VStack(spacing: 22) {
            header
            ScrollView {
                HStack(alignment: .top, spacing: Style.gap) {
                    qrCard.frame(width: 380)
                    VStack(spacing: Style.gap) {
                        if !model.keeper.phones.isEmpty || model.keeper.isNetworkDenied || model.devices.isUSBBlocked { yourPhones }
                        otherWays
                        if let message = pairing.message {
                            HStack(spacing: 10) {
                                Image(systemName: message.hasPrefix("Connected") ? "checkmark.circle.fill" : "info.circle.fill")
                                    .foregroundStyle(message.hasPrefix("Connected") ? Style.green : Style.secondary)
                                Text(message).font(.system(size: 13))
                                Spacer(minLength: 0)
                            }
                            .padding(18)
                            .card()
                            .transition(.opacity)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.never)
        }
        .screenMargins()
        .padding(.bottom, -24)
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
            CardHeader(title: "Pair with a QR code") {
                CircleButton(symbol: "arrow.clockwise", help: "New code", size: 36, tone: .clear) {
                    if let adb = model.adb { pairing.beginQRPairing(adb: adb) }
                }
                .background(Style.card.opacity(0.6), in: Circle())
            }
            ZStack {
                QRCodeView(text: pairing.qrPayload)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white))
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
        }
        .padding(22)
        .card(.lavender)
    }

    @ViewBuilder
    private var phaseStatus: some View {
        HStack(spacing: 8) {
            switch pairing.phase {
            case .idle:
                Text("Preparing…").foregroundStyle(Style.secondary)
            case .waitingForScan:
                ProgressView().controlSize(.small)
                Text("Waiting for your phone…").foregroundStyle(Style.secondary)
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

    // MARK: Header

    private var header: some View {
        let onWiFi = device?.isWireless == true
        return PageHeader(title: "Wireless",
                          subtitle: onWiFi ? nil : "Use your phone without a cable. Your phone and Mac need to be on the same Wi‑Fi network.",
                          status: onWiFi ? ("Connected over Wi‑Fi\(device.map { " at \($0.serial)" } ?? "")", Style.green) : nil) {
            if let device, device.isWireless {
                Button("Disconnect") {
                    if let adb = model.adb { model.keeper.disconnect(device) }
                }
                .glassStyle()
            }
            if let device, device.isUSB && !device.isWireless {
                Button {
                    if let adb = model.adb { pairing.switchToWiFi(device, adb: adb) }
                } label: {
                    if pairing.isBusy { ProgressView().controlSize(.small) } else { Label("Switch to Wi‑Fi", systemImage: "wifi") }
                }
                .prominentStyle()
                .disabled(pairing.isBusy || device.info.wifiIP == nil)
                .help(device.info.wifiIP == nil ? "Connect your phone to Wi‑Fi first" : "Keep working after you unplug the cable (\(device.info.wifiIP!))")
            }
        }
    }

    // MARK: Your phones

    private var yourPhones: some View {
        @Bindable var keeper = model.keeper
        return VStack(alignment: .leading, spacing: 14) {
            CardHeader(title: "Your phones", subtitle: "They connect by themselves when they’re on this Wi‑Fi or plugged in.").padding(.leading, 8)
            SavedPhonesList()
            VStack(spacing: 14) {
                SettingRow(title: "Stay reachable", isOn: $keeper.staysReachable,
                           text: "Android turns Wireless debugging off when the phone leaves Wi‑Fi. This turns it back on when it returns.")
                SettingRow(title: "Over its hotspot", isOn: $keeper.overHotspot,
                           text: "Also connect when this Mac is on the phone’s own hotspot. The phone keeps Android’s older debugging port open until it restarts, on every network it joins. Only computers it trusts get in, but that port isn’t encrypted.")
            }
            .padding(.horizontal, 8)
        }
        .padding(14).padding(.top, 6)
        .card()
    }

    // MARK: Other ways

    private var otherWays: some View {
        RowGroup("Other ways to connect") {
            IconRow(symbol: "number", title: "Pair with Code",
                    subtitle: "Wireless debugging › Pair device with pairing code", divider: false)
            HStack(spacing: 8) {
                TextField("IP address & port", text: $pairAddress, prompt: Text("192.168.1.20:37155")).fieldStyle(height: 34)
                TextField("Code", text: $pairCode, prompt: Text("123456")).fieldStyle(height: 34)
                    .frame(width: 96)
                Button("Pair") {
                    if let adb = model.adb { pairing.pair(address: pairAddress, code: pairCode, adb: adb) }
                }
                .disabled(pairAddress.isEmpty || pairCode.isEmpty || pairing.isBusy)
                .glassStyle()
            }
            .padding(.leading, 74)
            .padding(.trailing, 22)
            .padding(.bottom, 12)
            Rectangle().fill(Style.hairline).frame(height: 1).padding(.leading, 74).padding(.trailing, 22)

            IconRow(symbol: "network", title: "Connect to Address",
                    subtitle: "For a phone that’s already paired", divider: false)
            HStack(spacing: 8) {
                TextField("IP address", text: $connectAddress, prompt: Text("192.168.1.20:5555"))
                    .onSubmit(connect)
                    .fieldStyle(height: 34)
                Button("Connect", action: connect)
                    .disabled(connectAddress.isEmpty || pairing.isBusy)
                    .glassStyle()
            }
            .padding(.leading, 74)
            .padding(.trailing, 22)
            .padding(.bottom, 12)

            // Saved phones are above, by name.
            let others = pairing.nearby.filter { service in !model.keeper.phones.contains { service.name.hasPrefix("adb-" + $0.id) } }
            if !others.isEmpty {
                Rectangle().fill(Style.hairline).frame(height: 1).padding(.leading, 74).padding(.trailing, 22)
                ForEach(others) { service in
                    IconRow(symbol: "smartphone", title: service.name, subtitle: service.address,
                            divider: service.id != others.last?.id) {
                        Button("Connect") {
                            if let adb = model.adb { pairing.connect(address: service.address, adb: adb) }
                        }
                        .glassStyle()
                    }
                }
            }
        }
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
                .foregroundStyle(Style.onBlack)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Style.black))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A setting with what it does underneath, and its switch.
private struct SettingRow: View {
    let title: String
    @Binding var isOn: Bool
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(text).font(.system(size: 12)).foregroundStyle(Style.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn).toggleStyle(SwitchStyle())
        }
    }
}
