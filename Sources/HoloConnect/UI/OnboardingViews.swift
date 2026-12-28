import AppKit
import SwiftUI

/// Shown when adb isn't installed yet.
struct SetupView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let toolchain = model.toolchain
        ScrollView {
            VStack(spacing: 24) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                    .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                VStack(spacing: 8) {
                    Text("Welcome to holo.connect")
                        .heading(40)
                    Text("holo.connect uses two free, open-source tools to talk to your Android phone. Install them once and you’re all set.")
                        .font(.system(size: 15))
                        .foregroundStyle(Style.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                }

                VStack(spacing: 0) {
                    ToolRow(name: "Android Platform Tools", detail: "File transfer and phone control", installed: toolchain.hasADB, version: toolchain.adbVersion)
                    Divider().padding(.leading, 56)
                    ToolRow(name: "scrcpy", detail: "Screen mirroring and app windows", installed: toolchain.hasScrcpy, version: toolchain.scrcpyVersion)
                }
                .padding(.vertical, 6)
                .card()
                .frame(maxWidth: 480)

                if toolchain.brewPath != nil {
                    Button {
                        toolchain.installMissing()
                    } label: {
                        HStack(spacing: 8) {
                            if toolchain.isInstalling { ProgressView().controlSize(.small) }
                            Text(toolchain.isInstalling ? "Installing…" : "Install with Homebrew")
                        }
                        .frame(minWidth: 200)
                    }
                    .prominentStyle()
                    .controlSize(.large)
                    .disabled(toolchain.isInstalling)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Install Homebrew, then run this in Terminal:").font(.callout).foregroundStyle(Style.secondary)
                        CommandBox(command: "brew install --cask android-platform-tools && brew install scrcpy")
                        Link("Get Homebrew at brew.sh", destination: URL(string: "https://brew.sh")!)
                            .font(.callout)
                    }
                    .frame(maxWidth: 480)
                }

                if let error = toolchain.installError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .frame(maxWidth: 480)
                }

                if !toolchain.installLog.isEmpty {
                    DisclosureGroup("Details") {
                        ScrollView {
                            Text(toolchain.installLog)
                                .font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 150)
                    }
                    .frame(maxWidth: 480)
                }

                Button("Check Again") { model.refreshTools() }
                    .glassStyle()
            }
            .padding(48)
            .frame(maxWidth: .infinity)
        }
    }
}

struct ToolRow: View {
    let name: String
    let detail: String
    let installed: Bool
    let version: String?

    var body: some View {
        HStack(spacing: 14) {
            IconBadge(symbol: installed ? "checkmark" : "arrow.down", color: installed ? .green : .gray, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(Style.secondary)
            }
            Spacer()
            Text(installed ? (version.map { "Version \($0)" } ?? "Installed") : "Not installed")
                .font(.callout)
                .foregroundStyle(installed ? Color.secondary : Color.orange)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

struct CommandBox: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack {
            Text(command)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .lineLimit(2)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

/// Shown when no phone is connected: your saved phones and what's happening with them, or how to
/// connect the first one.
struct ConnectPhoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let plugged = model.devices.unreachableUSB.first
        if plugged == nil, !model.keeper.phones.isEmpty { lookingForSaved } else { firstPhone(plugged) }
    }

    private var hotspotNote: String {
        model.keeper.overHotspot
            ? "This Mac is on a phone’s hotspot. Plug your phone in once, and from then on it connects over its hotspot too, until the phone restarts."
            : "This Mac is on a phone’s hotspot. To connect over it, turn on “Over its hotspot” in Wireless."
    }

    private var lookingForSaved: some View {
        let phones = model.keeper.phones
        let statuses = phones.map { model.keeper.status[$0.id] ?? .searching }
        let off = zip(phones, statuses).first { $0.1 == .debuggingOff }?.0
        return ScrollView {
            VStack(spacing: 26) {
                PulsingPhone()
                VStack(spacing: 8) {
                    Text(statuses.contains(.connecting) ? "Connecting…" : (phones.count == 1 ? "Looking for \(phones[0].name)" : "Looking for Your Phones"))
                        .heading(34)
                        .contentTransition(.opacity)
                    Text(off.map { "\($0.name) is here, but its Wireless debugging is off. Plug it in for a moment and holo.connect turns it back on, or switch it on in Developer options." }
                         ?? (statuses.contains(.hotspotClosed) ? hotspotNote
                             : statuses.contains(.locating) ? "It’s on your Wi‑Fi. This takes a few seconds." : "It connects by itself as soon as it’s on this Wi‑Fi or plugged in."))
                        .font(.system(size: 15))
                        .foregroundStyle(Style.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 520)
                }
                SavedPhonesList()
                    .padding(12)
                    .card()
                    .frame(maxWidth: 540)
                Button { model.select(.wireless) } label: { Label("Add a Phone", systemImage: "plus").padding(.horizontal, 4) }
                    .glassStyle()
                    .controlSize(.large)
            }
            .padding(40)
            .frame(maxWidth: .infinity)
        }
    }

    private func firstPhone(_ plugged: USBPhone?) -> some View {
        let brand = plugged?.brand ?? .other
        return ScrollView {
            VStack(spacing: 30) {
                PulsingPhone()
                VStack(spacing: 8) {
                    Text(plugged == nil ? "Connect Your Android Phone" : "Almost There")
                        .heading(40)
                    Text(plugged.map { "Your \($0.name) is plugged in. Turn on USB debugging so holo.connect can talk to it." }
                         ?? "Plug it in with a USB cable, or pair it over Wi‑Fi.")
                        .font(.system(size: 15))
                        .foregroundStyle(Style.secondary)
                        .multilineTextAlignment(.center)
                    if let plugged {
                        Pill(symbol: "cable.connector", text: "\(plugged.name) · USB debugging off", tint: .orange)
                            .padding(.top, 4)
                    }
                }
                if model.keeper.isNetworkDenied || model.devices.isUSBBlocked { SavedPhonesList().padding(12).card().frame(maxWidth: 540) }
                VStack(alignment: .leading, spacing: 18) {
                    SetupStep(number: 1, title: "Turn on Developer options", detail: brand.developerOptionsHint)
                    SetupStep(number: 2, title: "Turn on USB debugging", detail: brand.usbDebuggingHint)
                    SetupStep(number: 3, title: plugged == nil ? "Connect and allow" : "Allow this Mac",
                              detail: plugged == nil
                                ? "Plug your phone into this Mac, then tap Allow when your phone asks."
                                : "Tap Allow when your phone asks. If nothing appears, unplug the cable and plug it back in.")
                }
                .padding(26)
                .card()
                .frame(maxWidth: 540)

                Button {
                    model.select(.wireless)
                } label: {
                    Label("Connect Wirelessly", systemImage: "wifi")
                        .padding(.horizontal, 6)
                }
                .glassStyle()
                .controlSize(.large)
            }
            .padding(48)
            .frame(maxWidth: .infinity)
        }
    }
}

struct SetupStep: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(.callout, design: .rounded).weight(.bold))
                .foregroundStyle(Style.onBlack)
                .frame(width: 28, height: 28)
                .background(Style.black, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(Style.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PulsingPhone: View {
    @State private var animate = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .stroke(Style.black.opacity(0.18), lineWidth: 1.5)
                    .frame(width: 120, height: 120)
                    .scaleEffect(animate ? 2.1 : 0.9)
                    .opacity(animate ? 0 : 0.9)
                    .animation(.easeOut(duration: 2.7).repeatForever(autoreverses: false).delay(Double(index) * 0.9), value: animate)
            }
            Circle()
                .fill(Style.lavender)
                .frame(width: 124, height: 124)
            Image(systemName: "smartphone")
                .font(.system(size: 52, weight: .light))
        }
        .frame(width: 260, height: 260)
        .onAppear { animate = true }
    }
}

/// Shown when a phone is connected but adb can't use it yet.
struct AuthorizeView: View {
    @Environment(AppModel.self) private var model
    let listing: DeviceListing

    private var isUnauthorized: Bool {
        listing.state == .unauthorized || listing.state == .authorizing
    }

    var body: some View {
        HStack(spacing: 56) {
            PhoneFrame(aspectRatio: 9 / 19.5) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.12, green: 0.16, blue: 0.3), Color(red: 0.05, green: 0.08, blue: 0.16)],
                                   startPoint: .top, endPoint: .bottom)
                    if isUnauthorized {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Allow USB debugging?").font(.system(size: 13, weight: .semibold))
                            Text("The computer’s RSA key fingerprint is: 3F:9A:…").font(.system(size: 9)).foregroundStyle(Style.secondary)
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.square.fill").foregroundStyle(.tint)
                                Text("Always allow from this computer").font(.system(size: 9))
                            }
                            HStack {
                                Spacer()
                                Text("Cancel").font(.system(size: 11, weight: .medium)).foregroundStyle(.tint)
                                Text("Allow").font(.system(size: 11, weight: .bold)).foregroundStyle(.tint)
                                    .padding(.leading, 12)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
                        .padding(12)
                        .environment(\.colorScheme, .light)
                    } else {
                        Image(systemName: "cable.connector.slash")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .frame(width: 200)

            VStack(alignment: .leading, spacing: 14) {
                Text(isUnauthorized ? "Check Your Phone" : "Reconnect Your Phone")
                    .heading(40)
                Text(isUnauthorized
                     ? "Tap **Allow** on the “Allow USB debugging?” prompt. Tick **Always allow from this computer** so you only need to do this once."
                     : "holo.connect can see a phone but can’t talk to it. Unplug the cable and plug it back in. If that doesn’t help, turn USB debugging off and on again.")
                    .font(.system(size: 15))
                    .foregroundStyle(Style.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if isUnauthorized {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for permission…").foregroundStyle(Style.secondary)
                    }
                    .padding(.top, 4)
                    Text("Don’t see the prompt? Unplug and reconnect the cable, and make sure your phone is unlocked.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                } else {
                    Button("Restart Connection") { model.devices.restartServer() }
                        .prominentStyle()
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: 420, alignment: .leading)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
