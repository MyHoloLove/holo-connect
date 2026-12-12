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
        HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                Text(isMirroring ? "Mirroring is on." : "Your phone, on your Mac.")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
                Text("See and control \(device.name) right here. Type with your keyboard, click and scroll with your trackpad, and copy and paste between devices.")
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if isMirroring {
                        Button {
                            model.mirror.sessions(for: device.id).filter { $0.kind == .screen }.forEach(model.mirror.stop)
                        } label: {
                            Label("Stop Mirroring", systemImage: "stop.fill")
                        }
                        .buttonStyle(PillButtonStyle())
                        Pill(symbol: "dot.radiowaves.left.and.right", text: "Live", tint: .white)
                    } else {
                        Button {
                            model.mirror.start(.screen, on: device)
                        } label: {
                            Label("Start Mirroring", systemImage: "play.fill")
                        }
                        .buttonStyle(PillButtonStyle())
                        .disabled(!model.toolchain.hasScrcpy)
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
            illustration
        }
        .padding(30)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.13, green: 0.17, blue: 0.42),
                                              Color(red: 0.16, green: 0.35, blue: 0.75),
                                              Color(red: 0.05, green: 0.62, blue: 0.62)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
                }
                .shadow(color: Color(red: 0.1, green: 0.3, blue: 0.7).opacity(0.3), radius: 20, y: 10)
        }
    }

    private var illustration: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Image(systemName: "smartphone")
                .font(.system(size: 64, weight: .ultraLight))
                .offset(x: 12, y: -4)
                .zIndex(1)
            Image(systemName: "laptopcomputer")
                .font(.system(size: 110, weight: .ultraLight))
        }
        .foregroundStyle(.white.opacity(0.92))
        .symbolEffect(.pulse, options: .repeating, isActive: isMirroring)
        .frame(width: 200)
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

    // MARK: Options

    private func options(_ mirror: MirrorManager) -> some View {
        @Bindable var mirror = mirror
        return VStack(alignment: .leading, spacing: 14) {
            Text("Options").font(.headline)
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
        self.padding(insets).modifier(CardBackground(radius: 16))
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
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(symbol: symbol, color: isEnabled ? color : .gray, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.callout.weight(.semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let note {
                        Text(note).font(.caption2.weight(.medium)).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .contentShape(Rectangle())
            .card(14, radius: 14)
            .scaleEffect(hovering && isEnabled ? 1.02 : 1)
            .opacity(isEnabled ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) { self.hovering = hovering }
        }
    }
}
