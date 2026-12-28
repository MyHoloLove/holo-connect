import AppKit
import SwiftUI

/// The phones this Mac knows, each with what's going on with it right now.
struct SavedPhonesList: View {
    @Environment(AppModel.self) private var model
    /// On a card (rows are soft) rather than on the canvas.
    var onSelect: () -> Void = {}

    var body: some View {
        VStack(spacing: 6) {
            if model.keeper.isNetworkDenied { NetworkAccessNote() }
            if model.devices.isUSBBlocked { BlockedCableNote() }
            ForEach(model.keeper.phones) { phone in
                SavedPhoneRow(phone: phone, onSelect: onSelect)
            }
        }
        .animation(.move, value: model.keeper.phones.map(\.id))
    }
}

struct SavedPhoneRow: View {
    @Environment(AppModel.self) private var model
    let phone: KnownPhone
    var onSelect: () -> Void
    @State private var hovering = false

    private var device: Device? { model.devices.devices.first { $0.id == phone.id } }
    private var status: ConnectionKeeper.Status { device != nil ? .connected : model.keeper.status[phone.id] ?? .searching }
    private var isShown: Bool { model.device?.id == phone.id }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "smartphone")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(status == .connected ? Style.onBlack : Style.black)
                .frame(width: 40, height: 40)
                .background(status == .connected ? Style.black : Style.card, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(phone.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                HStack(spacing: 6) {
                    if status == .connecting || status == .searching || status == .locating {
                        ProgressView().controlSize(.mini)
                    } else {
                        Circle().fill(color).frame(width: 6, height: 6)
                    }
                    Text(note).font(.system(size: 12)).foregroundStyle(Style.secondary).lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)
            switch status {
            case .connected where model.devices.devices.count > 1:
                if isShown { Tag(symbol: "checkmark", text: "Showing", tone: .lime) } else {
                    Button("Show") { model.devices.selectedID = phone.id; onSelect() }.buttonStyle(CapsuleStyle())
                }
            case .paused, .searching, .locating, .debuggingOff, .hotspotClosed:
                Button(status == .paused ? "Connect" : "Try Now") { model.keeper.connect(phone) }.buttonStyle(CapsuleStyle())
            case .needsPairing:
                Button("Pair Again") { model.select(.wireless); onSelect() }.buttonStyle(CapsuleStyle(tone: .black))
            default: EmptyView()
            }
            Menu {
                Toggle("Connect Automatically", isOn: Binding(get: { phone.connectsAutomatically }, set: { model.keeper.setAutomatic($0, phone) }))
                if let device, device.isWireless { Button("Disconnect Wi‑Fi") { model.keeper.disconnect(device) } }
                Divider()
                Button("Forget This Phone", role: .destructive) { model.keeper.forget(phone) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30).contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Options for \(phone.name)")
        }
        .padding(.leading, 10).padding(.trailing, 10)
        .frame(height: 62)
        .background(Style.soft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: status)
        .accessibilityElement(children: .contain)
    }

    private var color: Color {
        switch status {
        case .connected: Style.green
        case .debuggingOff, .needsPairing, .hotspotClosed: Style.orange
        default: Style.secondary
        }
    }

    private var note: String {
        switch status {
        case .connected:
            guard let device else { return "Connected" }
            return "Connected over \(device.isUSB && device.isWireless ? "USB and Wi‑Fi" : device.connectionLabel)"
        case .connecting: return "Connecting…"
        case .searching: return "Looking for it. Last here \(phone.lastConnected.formatted(.relative(presentation: .named)))"
        case .locating: return "It’s on your Wi‑Fi. Finding its connection…"
        case .debuggingOff: return "On your Wi‑Fi, but Wireless debugging is off"
        case .needsPairing: return "It no longer accepts this Mac"
        case .hotspotClosed: return model.keeper.overHotspot ? "On its hotspot? Plug it in once to connect" : "On its hotspot? Turn on “Over its hotspot”"
        case .paused: return phone.connectsAutomatically ? "Disconnected" : "Doesn’t connect automatically"
        }
    }
}

/// Something outside the app is in the way, and the place in System Settings that fixes it.
private struct BlockedNote: View {
    let symbol: String
    let title: String
    let text: String
    let settings: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Style.onLime)
                .frame(width: 40, height: 40).background(Style.lime, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .medium))
                Text(text).font(.system(size: 12)).foregroundStyle(Style.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + settings)!)
            }
            .buttonStyle(CapsuleStyle(tone: .black))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .background(Style.soft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// macOS asks once whether the app may use the local network; without it, Wi‑Fi can't work.
struct NetworkAccessNote: View {
    var body: some View {
        BlockedNote(symbol: "network.slash", title: "Let holo.connect use your local network",
                    text: "macOS is blocking it, so phones can’t be found over Wi‑Fi.", settings: "Privacy_LocalNetwork")
    }
}

/// macOS charges a new USB‑C accessory but lets no data through until someone clicks Allow.
struct BlockedCableNote: View {
    var body: some View {
        BlockedNote(symbol: "cable.connector.slash", title: "Your Mac is blocking the cable",
                    text: "Unplug it, plug it back in, and click Allow. To stop being asked, set “Allow accessories to connect” to “Automatically When Unlocked”.",
                    settings: "Security")
    }
}

/// The arrow beside the phone's name on the Overview: every saved phone, and a way to add one.
struct PhoneSwitcher: View {
    @Environment(AppModel.self) private var model
    @State private var isOpen = false

    var body: some View {
        CircleButton(symbol: "chevron.down", help: "Your phones", size: 24) { isOpen.toggle() }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Your phones").heading(17).padding(.leading, 4)
                    SavedPhonesList { isOpen = false }
                    Button { model.select(.wireless); isOpen = false } label: { Label("Add a Phone", systemImage: "plus") }
                        .buttonStyle(CapsuleStyle())
                }
                .padding(18)
                .frame(width: 430)
            }
    }
}
