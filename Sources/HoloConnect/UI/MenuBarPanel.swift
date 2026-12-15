import AppKit
import SwiftUI

/// The Control Center–style panel that drops down from the menu bar icon.
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let device = model.device {
                HStack(spacing: 12) {
                    PhoneGlyph(connected: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name).heading(17).lineLimit(1)
                        HStack(spacing: 4) {
                            Image(systemName: device.connectionSymbol)
                            Text(device.connectionLabel)
                            if let battery = device.info.battery {
                                Text("· \(battery.level)%")
                                if battery.isCharging { Image(systemName: "bolt.fill").foregroundStyle(.green) }
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let battery = device.info.battery {
                        Image(systemName: Self.batterySymbol(level: battery.level, charging: battery.isCharging))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(battery.level <= 20 && !battery.isCharging ? Color.orange : Color.primary,
                                             battery.isCharging ? Color.green : Color.secondary)
                            .font(.title3)
                            .help("\(battery.level)%")
                    }
                }

                GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    PanelButton(title: "Mirror", symbol: "rectangle.on.rectangle", isOn: model.mirror.isMirroringScreen(device.id)) {
                        model.mirror.start(.screen, on: device)
                    }
                    PanelButton(title: "Screenshot", symbol: "camera.viewfinder") { model.takeScreenshot() }
                    PanelButton(title: "Files", symbol: "folder.fill") { open(.location(.internalStorage)) }
                    PanelButton(title: "Photos", symbol: "photo.on.rectangle.angled") { open(.photos) }
                }
                }

                let sessions = model.mirror.sessions(for: device.id)
                if !sessions.isEmpty {
                    Divider()
                    ForEach(sessions) { session in
                        HStack {
                            Image(systemName: session.kind.symbol).foregroundStyle(.green)
                            Text(session.kind.title)
                            Spacer()
                            Button("Close") { model.mirror.stop(session) }
                                .buttonStyle(.borderless)
                        }
                        .font(.callout)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    PhoneGlyph(connected: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No Phone Connected").font(.headline)
                        Text("Plug in your phone or pair over Wi‑Fi.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if model.device != nil {
                HStack(spacing: 6) {
                    Image(systemName: model.continuity.clipboardConnected ? "doc.on.clipboard.fill" : "doc.on.clipboard")
                        .foregroundStyle(model.continuity.clipboardConnected ? Color.green : Color.secondary)
                    Text(model.continuity.clipboardConnected ? "Clipboard is shared" : "Clipboard sharing off")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Send Files…") { model.sendFilesToPhone() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            Divider()
            HStack {
                Button("Open holo.connect") { open(nil) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(16)
        .frame(width: 320)
        .task { model.start() }
    }

    static func batterySymbol(level: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private func open(_ item: SidebarItem?) {
        if let item { model.select(item) }
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct PanelButton: View {
    let title: String
    let symbol: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            // A round Liquid Glass control, tinted when on, like Control Center.
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isOn ? Style.onLime : Color.primary)
                    .frame(width: 44, height: 44)
                    .background(isOn ? AnyShapeStyle(Style.lime) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressStyle())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The phone glyph used for the connected phone (sidebar header, menu bar panel).
struct PhoneGlyph: View {
    let connected: Bool
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: connected ? "smartphone" : "iphone.slash")
            .font(.system(size: size * 0.47, weight: .medium))
            .foregroundStyle(connected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(width: size, height: size)
            .background(.quinary, in: Circle())
    }
}
