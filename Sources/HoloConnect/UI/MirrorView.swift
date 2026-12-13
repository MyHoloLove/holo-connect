import SwiftUI

struct MirrorView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    private var isMirroring: Bool { model.mirror.isMirroringScreen(device.id) }
    private var supportsVirtualDisplay: Bool { model.toolchain.supportsVirtualDisplays && device.info.sdk >= 29 }

    var body: some View {
        @Bindable var mirror = model.mirror
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                setup(mirror)
                modes
                shortcuts
                let sessions = model.mirror.sessions(for: device.id)
                if !sessions.isEmpty { activeSessions(sessions) }
            }
            .padding(.horizontal, 28)
            .padding(.top, 6)
            .padding(.bottom, 28)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Mirroring")
        .navigationSubtitle(device.name)
        .hidesToolbarTitle()
    }

    // MARK: Header

    private var status: (text: String, color: Color) {
        if isMirroring { return ("Mirroring \(device.name) · \(device.connectionLabel)", .green) }
        if !model.toolchain.hasScrcpy { return ("The mirroring service isn’t installed", .orange) }
        return ("Ready · \(device.name) over \(device.connectionLabel)", .green)
    }

    private var header: some View {
        PageHeader(symbol: "rectangle.on.rectangle", tint: .blue, title: "Screen Mirroring", status: status) {
            if isMirroring {
                Button {
                    model.mirror.sessions(for: device.id).filter { $0.kind == .screen }.forEach(model.mirror.stop)
                } label: {
                    Label("Stop Mirroring", systemImage: "stop.fill")
                }
                .prominentStyle(tint: .red)
            } else {
                Button {
                    model.mirror.start(.screen, on: device)
                } label: {
                    Label("Start Mirroring", systemImage: "play.fill")
                }
                .prominentStyle()
                .disabled(!model.toolchain.hasScrcpy)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Setup

    private func setup(_ mirror: MirrorManager) -> some View {
        @Bindable var mirror = mirror
        return RowGroup("Mirroring Setup") {
            IconRow(symbol: "macwindow", tint: .indigo, title: "Show inside holo.connect",
                    subtitle: "A phone-shaped window, like iPhone Mirroring") {
                RowToggle(isOn: $mirror.useNativeWindow)
            }
            IconRow(symbol: device.isWireless && !device.isUSB ? "wifi" : "cable.connector", tint: .blue, title: "Connection",
                    subtitle: device.isWireless && !device.isUSB ? "Using your phone’s Wi‑Fi connection" : "Using the USB cable") {
                Label(device.isUSB && device.isWireless ? "USB + Wi‑Fi" : device.connectionLabel, systemImage: device.connectionSymbol)
                    .foregroundStyle(.secondary)
            }
            IconRow(symbol: "checkmark.seal.fill", tint: model.toolchain.hasScrcpy ? .green : .orange, title: "Mirroring service",
                    subtitle: model.toolchain.hasScrcpy
                        ? "scrcpy \(model.toolchain.scrcpyVersion ?? "")".trimmingCharacters(in: .whitespaces)
                        : "holo.connect uses the free scrcpy tool for mirroring") {
                if model.toolchain.hasScrcpy {
                    StatusBadge(text: "Ready")
                } else if model.toolchain.brewPath != nil {
                    Button {
                        model.toolchain.installMissing()
                    } label: {
                        if model.toolchain.isInstalling {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Installing…") }
                        } else {
                            Text("Install")
                        }
                    }
                    .prominentStyle()
                    .disabled(model.toolchain.isInstalling)
                } else {
                    Text("brew install scrcpy").font(.callout.monospaced()).textSelection(.enabled)
                }
            }
            IconRow(symbol: "slider.horizontal.3", tint: .purple, title: "Quality", subtitle: qualityNote(mirror.quality)) {
                Picker("Quality", selection: $mirror.quality) {
                    ForEach(MirrorQuality.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 230)
            }
            IconRow(symbol: "speaker.wave.2.fill", tint: .pink, title: "Play phone audio on Mac", subtitle: "Android 11 or later") {
                RowToggle(isOn: $mirror.forwardAudio)
            }
            IconRow(symbol: "moon.fill", tint: .indigo, title: "Turn off phone screen", subtitle: "Saves battery while mirroring") {
                RowToggle(isOn: $mirror.turnScreenOff)
            }
            IconRow(symbol: "sun.max.fill", tint: .orange, title: "Keep phone awake") {
                RowToggle(isOn: $mirror.stayAwake)
            }
            IconRow(symbol: "pin.fill", tint: .teal, title: "Keep window on top") {
                RowToggle(isOn: $mirror.alwaysOnTop)
            }
            if !mirror.useNativeWindow {
                IconRow(symbol: "rectangle.dashed", tint: .gray, title: "Borderless window") {
                    RowToggle(isOn: $mirror.borderless)
                }
            }
            IconRow(symbol: "hand.tap.fill", tint: .cyan, title: "Show taps") {
                RowToggle(isOn: $mirror.showTouches)
            }
            IconRow(symbol: "record.circle", tint: .red, title: "Record to Movies folder",
                    subtitle: mirror.useNativeWindow ? "Uses scrcpy’s own window while recording" : nil, divider: false) {
                RowToggle(isOn: $mirror.record)
            }
        }
    }

    private func qualityNote(_ quality: MirrorQuality) -> String {
        switch quality {
        case .efficient: "Lighter on Wi‑Fi and battery, up to 30 fps"
        case .balanced: "Sharp and smooth, up to 60 fps"
        case .crisp: "Full resolution, up to 60 fps"
        }
    }

    // MARK: Modes

    private var modes: some View {
        RowGroup("More Ways to Connect") {
            IconRow(symbol: "macwindow.on.rectangle", tint: .indigo, title: "App Window",
                    subtitle: supportsVirtualDisplay ? "Run one Android app in its own Mac window" : "Needs Android 10+ and scrcpy 3+") {
                Button("Choose App…") { model.select(.apps) }
                    .glassStyle()
                    .disabled(!supportsVirtualDisplay || !model.toolchain.hasScrcpy)
            }
            IconRow(symbol: "display", tint: .teal, title: "Desktop Mode",
                    subtitle: supportsVirtualDisplay ? "A big, landscape Android desktop with resizable windows" : "Needs Android 10+ and scrcpy 3+") {
                Button("Open") { model.mirror.start(.desktop, on: device) }
                    .glassStyle()
                    .disabled(!supportsVirtualDisplay || !model.toolchain.hasScrcpy)
            }
            IconRow(symbol: "camera.fill", tint: .orange, title: "Camera",
                    subtitle: device.info.sdk >= 31 ? "Use your phone’s camera as a live view" : "Needs Android 12 or later", divider: false) {
                Menu("Open") {
                    Button("Back Camera") { model.mirror.start(.camera(front: false), on: device) }
                    Button("Front Camera") { model.mirror.start(.camera(front: true), on: device) }
                }
                .menuStyle(.button)
                .glassStyle()
                .fixedSize()
                .disabled(device.info.sdk < 31 || !model.toolchain.hasScrcpy)
            }
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        let native: [(String, String)] = [
            ("Click & drag", "Tap & swipe"),
            ("Two-finger swipe", "Swipe & fling"),
            ("Right-click  Esc", "Back"),
            ("⌘1", "Home"),
            ("⌘2", "Recent apps"),
            ("⌘3", "Notifications"),
            ("⌘C  ⌘V", "Copy & paste"),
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
            ("⌘C  ⌘V", "Copy & paste"),
            ("⌘F", "Full screen"),
            ("Drop a file", "Copy to Downloads"),
            ("Drop an APK", "Install it"),
        ]
        let items = model.mirror.useNativeWindow ? native : classic
        return RowGroup("In the Mirror Window") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                ForEach(items, id: \.0) { keys, action in
                    HStack {
                        KeyCap(text: keys)
                        Spacer(minLength: 8)
                        Text(action).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
    }

    private func activeSessions(_ sessions: [MirrorSession]) -> some View {
        RowGroup("Open Windows") {
            ForEach(sessions) { session in
                IconRow(symbol: session.kind.symbol, tint: .green, title: session.kind.title,
                        subtitle: "Started \(session.startedAt.formatted(.relative(presentation: .named)))",
                        divider: session.id != sessions.last?.id) {
                    Button("Close") { model.mirror.stop(session) }
                        .glassStyle()
                }
            }
        }
    }
}
