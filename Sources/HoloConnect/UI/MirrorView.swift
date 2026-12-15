import SwiftUI

struct MirrorView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    private var isMirroring: Bool { model.mirror.isMirroringScreen(device.id) }
    private var hasScrcpy: Bool { model.toolchain.hasScrcpy }
    private var supportsVirtualDisplay: Bool { model.toolchain.supportsVirtualDisplays && device.info.sdk >= 29 }

    var body: some View {
        @Bindable var mirror = model.mirror
        VStack(spacing: 22) {
            header
            ScrollView {
                VStack(spacing: Style.gap) {
                    if !hasScrcpy { installCard }
                    HStack(spacing: Style.gap) {
                        screenCard
                        appsCard
                        desktopCard
                        cameraCard
                    }
                    .frame(height: 300)
                    let sessions = model.mirror.sessions(for: device.id)
                    if !sessions.isEmpty { activeSessions(sessions) }
                    HStack(alignment: .top, spacing: Style.gap) {
                        options(mirror)
                        shortcuts.frame(width: 350)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.never)
        }
        .screenMargins()
        .padding(.bottom, -24)
        .navigationTitle("Mirroring")
        .task(id: device.id) {
            if let adb = model.adb { model.apps.load(device, adb: adb) } // icons for the App Window card
            if model.phoneScreen == nil { await model.refreshPhoneScreen() }
            if let adb = model.adb, model.insights.current.apps.isEmpty { await model.insights.watch(device, adb: adb) } // today's apps
        }
    }

    // MARK: Header

    private var status: (text: String, color: Color) {
        if isMirroring { return ("Mirroring over \(device.connectionLabel)", Style.green) }
        if !hasScrcpy { return ("The mirroring service isn’t installed", Style.orange) }
        return ("Ready over \(device.connectionLabel)", Style.green)
    }

    private var header: some View {
        @Bindable var mirror = model.mirror
        return PageHeader(title: "Mirroring", status: status) {
            PillPicker(selection: $mirror.quality, options: MirrorQuality.allCases.map { ($0, $0.title, nil) })
                .help(qualityNote(mirror.quality))
            if isMirroring {
                Button {
                    model.mirror.sessions(for: device.id).filter { $0.kind == .screen }.forEach(model.mirror.stop)
                } label: { Label("Stop Mirroring", systemImage: "stop.fill") }
                .prominentStyle(tint: .red)
            } else {
                Button { model.mirror.start(.screen, on: device) } label: { Label("Start Mirroring", systemImage: "play.fill") }
                    .prominentStyle()
                    .disabled(!hasScrcpy)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var installCard: some View {
        RowGroup {
            IconRow(symbol: "shippingbox", title: "Install scrcpy to start mirroring",
                    subtitle: "holo.connect uses this free, open-source tool to show your phone’s screen.", divider: false) {
                if model.toolchain.brewPath != nil {
                    Button(model.toolchain.isInstalling ? "Installing…" : "Install") { model.toolchain.installMissing() }
                        .prominentStyle()
                        .disabled(model.toolchain.isInstalling)
                } else {
                    Text("brew install scrcpy").font(.callout.monospaced()).textSelection(.enabled)
                }
            }
            .padding(.top, 8)
        }
    }

    // MARK: Modes

    private var screenCard: some View {
        ModeCard(tone: .lavender, title: "Screen", subtitle: "See and control your phone", enabled: hasScrcpy, active: isMirroring) {
            model.mirror.start(.screen, on: device)
        } art: {
            PhoneFrame(aspectRatio: device.info.aspectRatio) {
                if model.phoneIsAsleep {
                    SleepingScreen()
                } else if let screen = model.phoneScreen {
                    Image(nsImage: screen).resizable().interpolation(.high).scaledToFill()
                } else {
                    ScreenPlaceholder()
                }
            }
            .frame(width: 112)
            .shadow(color: Color(hex: 0x27304F).opacity(0.3), radius: 16, x: 6, y: 12)
            .offset(y: 26)
        }
    }

    private var appsCard: some View {
        ModeCard(tone: .white, title: "App Window", subtitle: supportsVirtualDisplay ? "One app in a Mac window" : "Needs Android 10 and scrcpy 3",
                 enabled: supportsVirtualDisplay && hasScrcpy) {
            model.select(.apps)
        } art: {
            let apps = favorites
            VStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { column in
                            let index = row * 3 + column
                            if index < apps.count {
                                PackageIcon(package: apps[index], device: device, size: 46)
                            } else {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Style.soft).frame(width: 46, height: 46)
                            }
                        }
                    }
                }
            }
            .offset(y: 4)
        }
    }

    /// The apps used most today, then anything else that was downloaded.
    private var favorites: [String] {
        var list = model.insights.current.apps.map(\.package)
        for app in model.apps.apps where !app.isSystem && !list.contains(app.package) {
            list.append(app.package)
            if list.count >= 9 { break }
        }
        return Array(list.prefix(9))
    }

    private var desktopCard: some View {
        ModeCard(tone: .night, title: "Desktop", subtitle: supportsVirtualDisplay ? "Android on a wide screen" : "Needs Android 10 and scrcpy 3",
                 enabled: supportsVirtualDisplay && hasScrcpy) {
            model.mirror.start(.desktop, on: device)
        } art: {
            ZStack {
                window(Color.white.opacity(0.1)).frame(width: 150, height: 96).offset(x: -34, y: -20)
                window(Style.teal.opacity(0.85)).frame(width: 112, height: 78).offset(x: 46, y: 4)
                window(Style.lime).frame(width: 92, height: 66).offset(x: -26, y: 34)
            }
        }
    }

    private func window(_ fill: Color) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 3.5) { ForEach(0..<3, id: \.self) { _ in Circle().fill(.black.opacity(0.35)).frame(width: 5, height: 5) } }
                    .padding(10)
            }
            .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }

    private var cameraCard: some View {
        ModeCard(tone: .mint, title: "Camera", subtitle: device.info.sdk >= 31 ? "Your phone’s camera, live" : "Needs Android 12",
                 enabled: device.info.sdk >= 31 && hasScrcpy) {
            model.mirror.start(.camera(front: false), on: device)
        } art: {
            ZStack {
                Circle().fill(Color(hex: 0x0B0D13)).frame(width: 128, height: 128)
                    .shadow(color: Color(hex: 0x0F3323).opacity(0.35), radius: 18, y: 12)
                ForEach(0..<40, id: \.self) { tick in
                    Capsule().fill(.white.opacity(tick.isMultiple(of: 5) ? 0.7 : 0.25)).frame(width: 1.5, height: tick.isMultiple(of: 5) ? 8 : 5)
                        .offset(y: -55).rotationEffect(.degrees(Double(tick) * 9))
                }
                Circle().fill(RadialGradient(colors: [Color(hex: 0x3E6B8C), Color(hex: 0x10202E), .black], center: .init(x: 0.36, y: 0.32), startRadius: 2, endRadius: 46))
                    .frame(width: 82, height: 82)
                Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1).frame(width: 82, height: 82)
                Circle().fill(.white.opacity(0.85)).frame(width: 9, height: 9).offset(x: -15, y: -17)
                Circle().fill(Style.lime).frame(width: 8, height: 8).offset(x: 48, y: 48)
            }
            .offset(y: 4)
        }
        .contextMenu { cameraMenu }
    }

    @ViewBuilder
    private var cameraMenu: some View {
        Button("Back Camera") { model.mirror.start(.camera(front: false), on: device) }
        Button("Front Camera") { model.mirror.start(.camera(front: true), on: device) }
    }

    // MARK: Options

    private func options(_ mirror: MirrorManager) -> some View {
        @Bindable var mirror = mirror
        return VStack(alignment: .leading, spacing: 14) {
            CardHeader(title: "Options", subtitle: qualityNote(mirror.quality)).padding(.leading, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ToggleRow(title: "Phone audio", symbol: "speaker.wave.2", detail: mirror.forwardAudio ? "Plays on this Mac" : "Stays on the phone", isOn: $mirror.forwardAudio)
                ToggleRow(title: "Phone screen off", symbol: "moon", detail: mirror.turnScreenOff ? "Dark while mirroring" : "Stays on", isOn: $mirror.turnScreenOff)
                ToggleRow(title: "Keep awake", symbol: "sun.max", isOn: $mirror.stayAwake)
                ToggleRow(title: "Always on top", symbol: "pin", isOn: $mirror.alwaysOnTop)
                ToggleRow(title: "Show taps", symbol: "hand.tap", isOn: $mirror.showTouches)
                ToggleRow(title: "Record", symbol: "record.circle", detail: mirror.record ? "Saves to Movies" : "Off", isOn: $mirror.record)
                ToggleRow(title: "Phone-shaped window", symbol: "smartphone", detail: mirror.useNativeWindow ? "Like iPhone Mirroring" : "Uses scrcpy’s window", isOn: $mirror.useNativeWindow)
                if !mirror.useNativeWindow {
                    ToggleRow(title: "Borderless", symbol: "rectangle.dashed", isOn: $mirror.borderless)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    private func qualityNote(_ quality: MirrorQuality) -> String {
        switch quality {
        case .efficient: "Efficient: lighter on Wi‑Fi and battery, up to 30 fps"
        case .balanced: "Balanced: sharp and smooth, up to 60 fps"
        case .crisp: "Crisp: full resolution, up to 60 fps"
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        let native: [(String, String)] = [
            ("Right-click  Esc", "Back"),
            ("⌘1", "Home"),
            ("⌘2", "Recent apps"),
            ("⌘3", "Notifications"),
            ("⌘C  ⌘V", "Copy and paste"),
            ("⌘A  ⌘Z", "Select all, undo"),
            ("⌘+  ⌘−", "Window size"),
            ("⌘W", "Close"),
        ]
        let classic: [(String, String)] = [
            ("Right-click", "Back"),
            ("⌘H", "Home"),
            ("⌘S", "Recent apps"),
            ("⌘P", "Power"),
            ("⌘↑  ⌘↓", "Volume"),
            ("⌘N", "Notifications"),
            ("⌘O", "Phone screen off"),
            ("⌘F", "Full screen"),
        ]
        let items = model.mirror.useNativeWindow ? native : classic
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Shortcuts", subtitle: "In the mirror window").padding(.bottom, 12)
            ForEach(items, id: \.0) { keys, action in
                HStack {
                    Text(action).font(.system(size: 12.5)).opacity(0.72)
                    Spacer(minLength: 8)
                    KeyCap(text: keys)
                }
                .frame(height: 32)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .padding(.leading, 4)
        .frame(maxHeight: .infinity)
        .foregroundStyle(.white)
        .card(.night)
    }

    private func activeSessions(_ sessions: [MirrorSession]) -> some View {
        RowGroup("Open windows") {
            ForEach(sessions) { session in
                IconRow(symbol: session.kind.symbol, title: session.kind.title,
                        subtitle: "Started \(session.startedAt.formatted(.relative(presentation: .named)))",
                        divider: session.id != sessions.last?.id) {
                    Button("Close") { model.mirror.stop(session) }.glassStyle()
                }
            }
        }
    }
}

/// A tall card for one way of mirroring: its picture, its name, and an arrow to open it.
private struct ModeCard<Art: View>: View {
    let tone: CardTone
    let title: String
    let subtitle: String
    var enabled = true
    var active = false
    let action: () -> Void
    @ViewBuilder var art: Art
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).heading(19)
                        Text(subtitle).font(.system(size: 12)).opacity(0.55).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .medium))
                        .rotationEffect(.degrees(hovering ? 45 : 0))
                        .foregroundStyle(hovering || active ? Style.onLime : (tone == .night ? .white : Style.black))
                        .frame(width: 36, height: 36)
                        .background(hovering || active ? Style.lime : (tone == .night ? .white.opacity(0.12) : (tone == .white ? Style.soft : Style.card.opacity(0.6))), in: Circle())
                }
                art
                    .scaleEffect(hovering ? 1.04 : 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.leading, 22).padding(.trailing, 16).padding(.top, 18)
            .foregroundStyle(tone == .night ? .white : Style.black)
            .card(tone)
            .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.5)
        .disabled(!enabled)
        .onHover { hovering = $0 && enabled }
        .animation(.spring(response: 0.36, dampingFraction: 0.75), value: hovering)
    }
}
