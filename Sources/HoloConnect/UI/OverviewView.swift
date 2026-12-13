import AppKit
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @State private var screen: NSImage?
    @State private var hoveringPhone = false
    @State private var showLinkPopover = false
    @State private var showDetails = false
    @State private var linkText = ""

    private var isMirroring: Bool { model.mirror.isMirroringScreen(device.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                titleRow
                hero
                DropZone(title: "Drop files or folders to send",
                         subtitle: "They go straight to your phone’s Downloads folder.",
                         onChoose: { model.sendFilesToPhone() },
                         onDrop: { model.sendFilesToPhone($0) })
                quickActions
                mediaCard
                recentActivity
            }
            .padding(.horizontal, 28)
            .padding(.top, 6)
            .padding(.bottom, 28)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
        .navigationSubtitle(device.name)
        .hidesToolbarTitle()
        .task(id: device.serial) { await livePreview() }
    }

    // MARK: Title

    private var titleRow: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Overview").font(.largeTitle.weight(.bold))
                Text("Your Android, right on your Mac.").font(.title3).foregroundStyle(.secondary)
            }
            Spacer()
            connectionMenu
        }
    }

    private var connectionMenu: some View {
        Menu {
            Section(device.isUSB && device.isWireless ? "Connected over USB and Wi‑Fi" : "Connected over \(device.connectionLabel)") {
                if let adb = model.adb {
                    if device.isUSB && !device.isWireless {
                        Button("Switch to Wi‑Fi", systemImage: "wifi") { model.pairing.switchToWiFi(device, adb: adb) }
                            .disabled(device.info.wifiIP == nil)
                    }
                    if device.isWireless {
                        Button("Disconnect Wi‑Fi", systemImage: "wifi.slash") { model.pairing.disconnectWireless(device, adb: adb) }
                    }
                }
                Button("Wireless Options…", systemImage: "antenna.radiowaves.left.and.right") { model.select(.wireless) }
                Button("Restart Connection", systemImage: "arrow.clockwise") { model.devices.restartServer() }
            }
        } label: {
            HStack(spacing: 7) {
                Circle().fill(Color.green).frame(width: 8, height: 8)
                Text("Connected").fontWeight(.medium)
            }
        }
        .menuStyle(.button)
        .glassStyle()
        .controlSize(.large)
        .fixedSize()
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 24) {
            phonePreview
            VStack(alignment: .leading, spacing: 10) {
                Text(isMirroring ? "\(device.name) is on your Mac" : "\(device.name) is ready")
                    .font(.title.weight(.bold))
                    .lineLimit(2)
                    .contentTransition(.opacity)
                Text(subtitle).foregroundStyle(.secondary)
                FlowLayout(spacing: 6) {
                    Chip(symbol: device.connectionSymbol,
                         text: device.isUSB && device.isWireless ? "USB + Wi‑Fi" : device.connectionLabel)
                    if let battery = device.info.battery {
                        Chip(symbol: MenuBarPanel.batterySymbol(level: battery.level, charging: battery.isCharging),
                             text: "\(battery.level)% · \(batteryStatus(battery))",
                             tint: battery.isCharging ? .green : (battery.level <= 20 ? .orange : nil))
                    }
                    if let storage = device.info.storage {
                        Chip(symbol: "internaldrive", text: "\(Format.bytes(storage.available)) free")
                    }
                    if isMirroring {
                        Chip(symbol: "dot.radiowaves.left.and.right", text: "Mirroring", tint: .green)
                    }
                    if model.transfers.hasActive {
                        Chip(symbol: "arrow.up.arrow.down", text: "Transferring", tint: .orange)
                    }
                }
                if let storage = device.info.storage {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: min(1, storage.fraction)).progressViewStyle(.linear).tint(.blue)
                        Text("\(Format.bytes(storage.used)) of \(Format.bytes(storage.total)) used")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 360)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 10) {
                if isMirroring {
                    Button {
                        model.mirror.sessions(for: device.id).filter { $0.kind == .screen }.forEach(model.mirror.stop)
                    } label: {
                        Label("Stop Mirroring", systemImage: "stop.fill")
                    }
                    .prominentStyle(tint: .red)
                } else {
                    Button { model.mirror.start(.screen, on: device) } label: {
                        Label("Mirror Screen", systemImage: "rectangle.on.rectangle")
                    }
                    .prominentStyle()
                    .disabled(!model.toolchain.hasScrcpy)
                }
                Button { showDetails = true } label: {
                    Label("Details", systemImage: "list.bullet.rectangle")
                }
                .glassStyle()
                .popover(isPresented: $showDetails, arrowEdge: .bottom) { detailsPopover }
            }
            .controlSize(.large)
        }
        .padding(22)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var phonePreview: some View {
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
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(10)
                        .glassBackground(in: Circle())
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
        }
        .frame(width: 104)
        .scaleEffect(hoveringPhone ? 1.02 : 1)
        .onHover { hovering in
            withAnimation(.spring(response: 0.3)) { hoveringPhone = hovering }
        }
        .onTapGesture { model.mirror.start(.screen, on: device) }
        .help("Click to mirror your phone")
    }

    private func livePreview() async {
        guard let adb = model.adb else { return }
        while !Task.isCancelled {
            if NSApp.isActive,
               let data = try? await adb.screenshot(device.serial),
               let image = NSImage(data: data) {
                withAnimation(.easeInOut(duration: 0.3)) { screen = image }
                model.phoneScreen = image
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        let model = device.info.model
        if !model.isEmpty && model != device.name { parts.append("\(device.info.maker) \(model)") }
        if !device.info.androidVersion.isEmpty { parts.append("Android \(device.info.androidVersion)") }
        return parts.joined(separator: " · ")
    }

    private func batteryStatus(_ battery: BatteryInfo?) -> String {
        guard let battery else { return "Unavailable" }
        if battery.isFull { return "Full" }
        if battery.isCharging { return "Charging" }
        return "On battery"
    }

    private var detailsPopover: some View {
        let info = device.info
        let rows: [(String, String)] = [
            ("Model", [info.maker, info.model].filter { !$0.isEmpty }.joined(separator: " ")),
            ("Android", info.androidVersion.isEmpty ? "" : "\(info.androidVersion) (API \(info.sdk))"),
            ("Security patch", info.securityPatch ?? ""),
            ("Display", info.screenWidth.map { "\($0) × \(info.screenHeight ?? 0)" } ?? ""),
            ("Battery temperature", info.battery?.temperature.map { String(format: "%.1f °C", $0) } ?? ""),
            ("Wi‑Fi address", info.wifiIP ?? ""),
            ("Serial number", info.hardwareSerial ?? device.id),
        ].filter { !$0.1.isEmpty }
        return VStack(alignment: .leading, spacing: 0) {
            Text("About \(device.name)").font(.headline).padding(.bottom, 8)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack {
                    Text(row.0)
                    Spacer(minLength: 24)
                    Text(row.1).foregroundStyle(.secondary).textSelection(.enabled)
                }
                .padding(.vertical, 7)
                if index < rows.count - 1 { Divider() }
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    // MARK: Actions

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick Actions").font(.title3.weight(.semibold))
            GlassGroup(spacing: 12) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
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
            TintedIcon(symbol: "music.note", tint: .pink, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text("Media & Volume").font(.headline)
                Text("Control what’s playing on your phone").font(.callout).foregroundStyle(.secondary)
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
        .padding(16)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Recent activity

    private var recentActivity: some View {
        let continuity = model.continuity
        let latestNotification = continuity.notifications.first
        let unread = continuity.recentUnreadCount
        let lastCall = continuity.callLog.first
        let activeTransfers = model.transfers.transfers.filter(\.isActive)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Recent Activity").font(.title3.weight(.semibold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                ActivityCard(symbol: "bell.badge", tint: .red, title: "Notifications",
                             subtitle: latestNotification.map { "\($0.title)" } ?? "Nothing new on your phone",
                             count: continuity.notifications.count) { model.select(.notifications) }
                ActivityCard(symbol: "message", tint: .green, title: "Messages",
                             subtitle: unread > 0 ? "\(unread) unread" : (continuity.conversations.first.map { "Latest from \($0.title)" } ?? "No messages yet"),
                             count: unread) { model.select(.messages) }
                ActivityCard(symbol: "phone", tint: .blue, title: "Calls",
                             subtitle: lastCall.map { "\(Self.callWord($0.kind)) \($0.title) · \($0.date.formatted(.relative(presentation: .named)))" } ?? "No recent calls") {
                    model.select(.calls)
                }
                ActivityCard(symbol: "arrow.up.arrow.down", tint: .orange, title: "Transfers",
                             subtitle: activeTransfers.isEmpty
                                ? (model.transfers.transfers.first.map { "Last: \($0.title)" } ?? "Files you send land in Downloads")
                                : "\(activeTransfers.count) in progress",
                             count: activeTransfers.count) { model.select(.location(.downloads)) }
            }
        }
    }

    private static func callWord(_ kind: CallRecord.Kind) -> String {
        switch kind {
        case .incoming: "From"
        case .outgoing: "To"
        case .missed: "Missed from"
        default: "With"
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
            GeometryReader { geo in
                // Sized to the phone, so it reads the same in a small preview and a large one.
                let width = geo.size.width
                TimelineView(.everyMinute) { context in
                    VStack(spacing: width * 0.01) {
                        Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.system(size: max(6, width * 0.05), weight: .medium))
                        Text(context.date.formatted(.dateTime.hour().minute()))
                            .font(.system(size: width * 0.19, weight: .light, design: .rounded))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.top, width * 0.24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }
}
