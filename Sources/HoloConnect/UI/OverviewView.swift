import AppKit
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @State private var screen: NSImage?
    @State private var hoveringPhone = false
    @State private var showLinkPopover = false
    @State private var linkText = ""

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 40) {
                phoneColumn
                VStack(alignment: .leading, spacing: 26) {
                    header
                    statusCards
                    quickActions
                    mediaCard
                    aboutCard
                }
                .frame(minWidth: 380, maxWidth: 640, alignment: .leading)
            }
            .padding(36)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
        .navigationSubtitle(device.name)
        .task(id: device.serial) { await livePreview() }
    }

    // MARK: Phone

    private var phoneColumn: some View {
        VStack(spacing: 14) {
            PhoneFrame(aspectRatio: device.info.aspectRatio) {
                ZStack {
                    Color.black
                    if let screen {
                        Image(nsImage: screen)
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    } else {
                        ScreenPlaceholder()
                    }
                    if hoveringPhone {
                        Label("Mirror Screen", systemImage: "rectangle.on.rectangle")
                            .font(.callout.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .glassBackground(in: Capsule())
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
            }
            .frame(width: 236)
            .scaleEffect(hoveringPhone ? 1.015 : 1)
            .onHover { hovering in
                withAnimation(.spring(response: 0.3)) { hoveringPhone = hovering }
            }
            .onTapGesture { model.mirror.start(.screen, on: device) }
            .help("Click to mirror your phone")

            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text("Live preview").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func livePreview() async {
        guard let adb = model.adb else { return }
        while !Task.isCancelled {
            if NSApp.isActive,
               let data = try? await adb.screenshot(device.serial),
               let image = NSImage(data: data) {
                withAnimation(.easeInOut(duration: 0.3)) { screen = image }
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(device.name)
                .font(.system(size: 34, weight: .bold))
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Pill(symbol: device.connectionSymbol,
                     text: device.isUSB && device.isWireless ? "USB + Wi‑Fi" : device.connectionLabel,
                     tint: .blue)
                if model.mirror.isMirroringScreen(device.id) {
                    Pill(symbol: "dot.radiowaves.left.and.right", text: "Mirroring", tint: .green)
                }
                if model.transfers.hasActive {
                    Pill(symbol: "arrow.down.circle", text: "Transferring", tint: .orange)
                }
            }
            .padding(.top, 2)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        let model = device.info.model
        if !model.isEmpty && model != device.name { parts.append("\(device.info.maker) \(model)") }
        if !device.info.androidVersion.isEmpty { parts.append("Android \(device.info.androidVersion)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Status

    private var statusCards: some View {
        HStack(alignment: .top, spacing: 14) {
            batteryCard
            storageCard
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var batteryCard: some View {
        let battery = device.info.battery
        let level = battery?.level ?? 0
        let tint: Color = level <= 10 ? .red : (level <= 20 && !(battery?.isCharging ?? false) ? .orange : .green)
        return HStack(spacing: 14) {
            Gauge(value: Double(level), in: 0...100) {
                Image(systemName: battery?.isCharging == true ? "bolt.fill" : "battery.100")
            } currentValueLabel: {
                Text(battery == nil ? "--" : "\(level)")
                    .contentTransition(.numericText())
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(tint)
            VStack(alignment: .leading, spacing: 3) {
                Label("Battery", systemImage: battery?.isCharging == true ? "bolt.fill" : "battery.75percent")
                    .font(.headline)
                    .labelStyle(.titleOnly)
                Text(batteryStatus(battery)).foregroundStyle(.secondary)
                if let temperature = battery?.temperature {
                    Text(String(format: "%.1f °C", temperature)).font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func batteryStatus(_ battery: BatteryInfo?) -> String {
        guard let battery else { return "Unavailable" }
        if battery.isFull { return "Fully charged" }
        if battery.isCharging { return "Charging" }
        return "On battery"
    }

    private var storageCard: some View {
        let storage = device.info.storage
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Storage").font(.headline)
                Spacer()
                if let storage {
                    Text("\(Format.bytes(storage.available)) free")
                        .foregroundStyle(.secondary)
                }
            }
            ProgressView(value: min(1, storage?.fraction ?? 0))
                .progressViewStyle(.linear)
                .tint(.blue)
            Text(storage.map { "\(Format.bytes($0.used)) of \(Format.bytes($0.total)) used" } ?? "Unavailable")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    // MARK: Actions

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick Actions").font(.title3.weight(.semibold))
            GlassGroup(spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                ActionTile(title: "Mirror Screen", subtitle: "Control from your Mac", symbol: "rectangle.on.rectangle", color: .blue) {
                    model.mirror.start(.screen, on: device)
                }
                ActionTile(title: "Screenshot", subtitle: "Save to \(Preferences.screenshotFolder.lastPathComponent)", symbol: "camera.viewfinder", color: .purple) {
                    model.takeScreenshot()
                }
                ActionTile(title: "Send Link", subtitle: "Open on your phone", symbol: "link", color: .orange) {
                    linkText = Self.clipboardLink() ?? ""
                    showLinkPopover = true
                }
                .popover(isPresented: $showLinkPopover, arrowEdge: .bottom) { linkPopover }
                ActionTile(title: "Browse Files", subtitle: "Internal storage", symbol: "folder.fill", color: .cyan) {
                    model.select(.location(.internalStorage))
                }
                ActionTile(title: "Photos", subtitle: "Recent pictures", symbol: "photo.on.rectangle.angled", color: .pink) {
                    model.select(.photos)
                }
                ActionTile(title: "Lock or Wake", subtitle: "Press the power key", symbol: "lock.fill", color: .gray) {
                    model.sendKey(26)
                }
            }
            }
        }
    }

    private var linkPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Open a Link on \(device.name)").font(.headline)
            TextField("https://", text: $linkText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 300)
                .onSubmit(sendLink)
            HStack {
                Spacer()
                Button("Cancel") { showLinkPopover = false }
                Button("Open on Phone", action: sendLink)
                    .keyboardShortcut(.defaultAction)
                    .disabled(linkText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
    }

    private func sendLink() {
        model.openOnPhone(linkText)
        showLinkPopover = false
    }

    private static func clipboardLink() -> String? {
        guard let string = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              string.count < 2000, string.hasPrefix("http") else { return nil }
        return string
    }

    private var mediaCard: some View {
        HStack(spacing: 14) {
            IconBadge(symbol: "music.note", color: .red, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("Media & Volume").font(.headline)
                Text("Control what’s playing on your phone").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    MediaButton(symbol: "backward.fill", help: "Previous") { model.sendKey(88) }
                    MediaButton(symbol: "playpause.fill", large: true, help: "Play or Pause") { model.sendKey(85) }
                    MediaButton(symbol: "forward.fill", help: "Next") { model.sendKey(87) }
                    MediaButton(symbol: "speaker.wave.1.fill", help: "Volume Down") { model.sendKey(25) }
                        .padding(.leading, 8)
                    MediaButton(symbol: "speaker.wave.3.fill", help: "Volume Up") { model.sendKey(24) }
                }
            }
        }
        .card()
    }

    private var aboutCard: some View {
        let info = device.info
        let rows: [(String, String)] = [
            ("Model", [info.maker, info.model].filter { !$0.isEmpty }.joined(separator: " ")),
            ("Android", info.androidVersion.isEmpty ? "" : "\(info.androidVersion) (API \(info.sdk))"),
            ("Security patch", info.securityPatch ?? ""),
            ("Display", info.screenWidth.map { "\($0) × \(info.screenHeight ?? 0)" } ?? ""),
            ("Wi‑Fi address", info.wifiIP ?? ""),
            ("Serial number", info.hardwareSerial ?? device.id),
        ].filter { !$0.1.isEmpty }

        return VStack(alignment: .leading, spacing: 12) {
            Text("About").font(.title3.weight(.semibold))
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack {
                        Text(row.0)
                        Spacer(minLength: 16)
                        Text(row.1)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 9)
                    if index < rows.count - 1 { Divider() }
                }
            }
            .card(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
        }
    }
}

private extension View {
    func card(_ insets: EdgeInsets) -> some View {
        self.padding(insets).modifier(CardBackground(radius: 14))
    }
}

struct ActionTile: View {
    let title: String
    var subtitle: String?
    let symbol: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                IconBadge(symbol: symbol, color: color, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .contentShape(Rectangle())
        }
        .glassTileStyle()
    }
}

struct MediaButton: View {
    let symbol: String
    var large = false
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: large ? 15 : 12, weight: .semibold))
                .frame(width: large ? 26 : 18, height: large ? 26 : 18)
        }
        .glassCircleStyle()
        .controlSize(large ? .large : .regular)
        .help(help)
    }
}

/// A lock-screen–style stand-in shown until the first live screenshot arrives.
struct ScreenPlaceholder: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.1, green: 0.2, blue: 0.45), Color(red: 0.05, green: 0.45, blue: 0.5), Color(red: 0.1, green: 0.6, blue: 0.45)],
                           startPoint: .top, endPoint: .bottom)
            TimelineView(.everyMinute) { context in
                VStack(spacing: 2) {
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.system(size: 11, weight: .medium))
                    Text(context.date.formatted(.dateTime.hour().minute()))
                        .font(.system(size: 44, weight: .light, design: .rounded))
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.top, 54)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
}
