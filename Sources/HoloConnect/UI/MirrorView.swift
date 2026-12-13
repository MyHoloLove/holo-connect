import SwiftUI

struct MirrorView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    private var isMirroring: Bool { model.mirror.isMirroringScreen(device.id) }
    private var supportsVirtualDisplay: Bool { model.toolchain.supportsVirtualDisplays && device.info.sdk >= 29 }

    var body: some View {
        @Bindable var mirror = model.mirror
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                hero
                if !model.toolchain.hasScrcpy { installBanner }
                modes
                HStack(alignment: .top, spacing: 16) {
                    options(mirror)
                    shortcuts
                }
                let sessions = model.mirror.sessions(for: device.id)
                if !sessions.isEmpty { activeSessions(sessions) }
            }
            .padding(32)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Mirroring")
        .navigationSubtitle(device.name)
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 14) {
            illustration
                .padding(.bottom, 4)
            Text(isMirroring ? "Mirroring is on" : "Your phone, on your Mac")
                .font(.largeTitle.weight(.bold))
                .contentTransition(.opacity)
            Text("See and control \(device.name) right here. Type with your keyboard, click and scroll with your trackpad, and copy and paste between devices.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if isMirroring {
                    Button {
                        model.mirror.sessions(for: device.id).filter { $0.kind == .screen }.forEach(model.mirror.stop)
                    } label: {
                        Label("Stop Mirroring", systemImage: "stop.fill")
                            .padding(.horizontal, 6)
                    }
                    .glassStyle()
                } else {
                    Button {
                        model.mirror.start(.screen, on: device)
                    } label: {
                        Label("Start Mirroring", systemImage: "play.fill")
                            .padding(.horizontal, 6)
                    }
                    .prominentStyle()
                    .disabled(!model.toolchain.hasScrcpy)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .controlSize(.extraLarge)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }

    private var illustration: some View {
        HStack(alignment: .bottom, spacing: -6) {
            Image(systemName: "smartphone")
                .font(.system(size: 54, weight: .light))
                .zIndex(1)
            Image(systemName: "laptopcomputer")
                .font(.system(size: 92, weight: .light))
        }
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(.tint)
        .symbolEffect(.pulse, options: .repeating, isActive: isMirroring)
    }

    private var installBanner: some View {
        HStack(spacing: 14) {
            IconBadge(symbol: "exclamationmark.triangle.fill", color: .orange, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("scrcpy isn’t installed").font(.headline)
                Text("holo.connect uses the free scrcpy tool for mirroring.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.toolchain.brewPath != nil {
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
        .card()
    }

    // MARK: Modes

    private var modes: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("More Ways to Connect").font(.title3.weight(.semibold))
            GlassGroup(spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                ModeCard(title: "App Window", subtitle: "Run one Android app in its own Mac window", symbol: "macwindow", color: .indigo,
                         note: supportsVirtualDisplay ? nil : "Android 10+ and scrcpy 3+") {
                    model.select(.apps)
                }
                ModeCard(title: "Desktop Mode", subtitle: "A big, landscape Android desktop", symbol: "display", color: .teal,
                         note: supportsVirtualDisplay ? nil : "Android 10+ and scrcpy 3+") {
                    model.mirror.start(.desktop, on: device)
                }
                .disabled(!supportsVirtualDisplay || !model.toolchain.hasScrcpy)

                ModeCard(title: "Camera", subtitle: "Use your phone’s camera as a live view", symbol: "camera.fill", color: .orange,
                         note: device.info.sdk >= 31 ? nil : "Android 12+") {
                    model.mirror.start(.camera(front: false), on: device)
                }
                .disabled(device.info.sdk < 31 || !model.toolchain.hasScrcpy)
                .contextMenu {
                    Button("Back Camera") { model.mirror.start(.camera(front: false), on: device) }
                    Button("Front Camera") { model.mirror.start(.camera(front: true), on: device) }
                }
            }
            }
        }
    }

    // MARK: Options

    private func options(_ mirror: MirrorManager) -> some View {
        @Bindable var mirror = mirror
        return VStack(alignment: .leading, spacing: 14) {
            Text("Options").font(.headline).padding(.bottom, 2)
            SettingRow(title: "Quality") {
                Picker("Quality", selection: $mirror.quality) {
                    ForEach(MirrorQuality.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 230)
            }
            Divider()
            ToggleRow(title: "Show inside holo.connect", subtitle: "A phone-shaped window, like iPhone Mirroring", isOn: $mirror.useNativeWindow)
            ToggleRow(title: "Play phone audio on Mac", subtitle: "Android 11 or later", isOn: $mirror.forwardAudio)
            ToggleRow(title: "Turn off phone screen", subtitle: "Saves battery while mirroring", isOn: $mirror.turnScreenOff)
            ToggleRow(title: "Keep phone awake", isOn: $mirror.stayAwake)
            ToggleRow(title: "Keep window on top", isOn: $mirror.alwaysOnTop)
            if !mirror.useNativeWindow {
                ToggleRow(title: "Borderless window", isOn: $mirror.borderless)
            }
            ToggleRow(title: "Show taps", isOn: $mirror.showTouches)
            ToggleRow(title: "Record to Movies folder", subtitle: mirror.useNativeWindow ? "Uses scrcpy’s own window while recording" : nil, isOn: $mirror.record)
        }
        .frame(maxWidth: .infinity)
        .card()
    }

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
        return VStack(alignment: .leading, spacing: 12) {
            Text("In the Mirror Window").font(.headline)
            VStack(spacing: 9) {
                ForEach(items, id: \.0) { keys, action in
                    HStack {
                        KeyCap(text: keys)
                        Spacer()
                        Text(action).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
        }
        .frame(width: 280)
        .card()
    }

    private func activeSessions(_ sessions: [MirrorSession]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Open Windows").font(.title3.weight(.semibold))
            VStack(spacing: 0) {
                ForEach(sessions) { session in
                    HStack(spacing: 12) {
                        IconBadge(symbol: session.kind.symbol, color: .green, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.kind.title).font(.callout.weight(.medium))
                            Text("Started \(session.startedAt, style: .relative) ago").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Close") { model.mirror.stop(session) }
                            .glassStyle()
                    }
                    .padding(.vertical, 8)
                    if session.id != sessions.last?.id { Divider() }
                }
            }
            .card(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        }
    }
}

private extension View {
    func card(_ insets: EdgeInsets) -> some View {
        self.padding(insets).modifier(CardBackground(radius: 14))
    }
}

struct ModeCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color
    var note: String?
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(symbol: symbol, color: isEnabled ? color : .gray, size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let note {
                        Text(note).font(.caption2.weight(.medium)).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
            .padding(6)
            .contentShape(Rectangle())
        }
        .glassTileStyle()
    }
}
