import AppKit
import QuickLook
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 236, max: 300)
        } detail: {
            DetailRouter()
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        TransfersButton()
                    }
                }
        }
        .overlay(alignment: .bottom) { ToastOverlay() }
        .background(LayoutProbe())
        .quickLookPreview($model.previewURL)
        .task { model.start() }
        .alert("Mirroring Stopped", isPresented: Binding(
            get: { model.mirror.lastError != nil },
            set: { if !$0 { model.mirror.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.mirror.lastError ?? "")
        }
    }
}

// MARK: - Detail routing

struct DetailRouter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if !model.toolchain.hasADB {
                SetupView()
            } else if let device = model.device {
                content(for: device)
            } else if model.sidebar == .wireless {
                WirelessView(device: nil)
            } else if !model.devices.hasPolled {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let pending = model.devices.pending.first {
                AuthorizeView(listing: pending)
            } else {
                ConnectPhoneView()
            }
        }
        .appBackground()
    }

    @ViewBuilder
    private func content(for device: Device) -> some View {
        switch model.sidebar ?? .overview {
        case .overview: OverviewView(device: device)
        case .mirroring: MirrorView(device: device)
        case .apps: AppsView(device: device)
        case .photos: PhotosView(device: device)
        case .wireless: WirelessView(device: device)
        case .location: FilesView(device: device)
        case .messages: MessagesView(device: device)
        case .calls: CallsView(device: device)
        case .notifications: NotificationsView(device: device)
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @AppStorage("sidebar.locationsExpanded") private var locationsExpanded = true

    var body: some View {
        let selection = Binding<SidebarItem?>(
            get: { model.sidebar },
            set: { model.select($0) }
        )
        List(selection: selection) {
            Section("Phone") {
                Label("Overview", systemImage: "rectangle.grid.2x2").tag(SidebarItem.overview)
                Label("Mirroring", systemImage: "rectangle.on.rectangle").tag(SidebarItem.mirroring)
                Label("Apps", systemImage: "square.grid.3x3").tag(SidebarItem.apps)
                Label("Photos", systemImage: "photo.on.rectangle.angled").tag(SidebarItem.photos)
            }
            Section("Continuity") {
                Label("Messages", systemImage: "message")
                    .badge(model.continuity.recentUnreadCount)
                    .tag(SidebarItem.messages)
                Label("Calls", systemImage: "phone")
                    .tag(SidebarItem.calls)
                Label("Notifications", systemImage: "bell.badge")
                    .badge(model.continuity.notifications.count)
                    .tag(SidebarItem.notifications)
            }
            Section("Locations", isExpanded: $locationsExpanded) {
                ForEach(StorageLocation.allCases) { location in
                    Label(location.title, systemImage: location.symbol)
                        .tag(SidebarItem.location(location))
                }
            }
            Section("Connect") {
                Label("Wireless", systemImage: "wifi").tag(SidebarItem.wireless)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 12) {
                AppIdentity()
                DeviceCard()
                if model.device != nil { QuickControls() }
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
    }
}

/// holo.connect's icon and name at the top of the sidebar.
struct AppIdentity: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 46, height: 46)
            Text("holo.connect").font(.headline)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The connected phone: a picture of its screen, name, connection and battery, and a menu of
/// things to do with it.
struct DeviceCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let device = model.device
        HStack(spacing: 11) {
            if let device {
                PhoneThumbnail(image: model.phoneScreen, width: 26)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(device.name).font(.headline).lineLimit(1)
                        Spacer(minLength: 0)
                        if model.devices.devices.count > 1 { phoneSwitcher(current: device) }
                    }
                    HStack(spacing: 5) {
                        Image(systemName: device.connectionSymbol)
                        Text(device.connectionLabel).lineLimit(1)
                        Spacer(minLength: 4)
                        if let battery = device.info.battery {
                            Image(systemName: MenuBarPanel.batterySymbol(level: battery.level, charging: battery.isCharging))
                                .foregroundStyle(battery.isCharging ? Color.green : Color.secondary)
                            Text("\(battery.level)%")
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        actionsMenu(device)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } else {
                PhoneGlyph(connected: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Phone").font(.headline)
                    Text(model.devices.pending.isEmpty ? "Not connected" : "Waiting for approval")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.smooth, value: device)
    }

    private func phoneSwitcher(current: Device) -> some View {
        Menu {
            ForEach(model.devices.devices) { other in
                Button {
                    model.devices.selectedID = other.id
                } label: {
                    if other.id == current.id { Label(other.name, systemImage: "checkmark") } else { Text(other.name) }
                }
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Switch phone")
    }

    private func actionsMenu(_ device: Device) -> some View {
        Menu {
            Button("Mirror Screen", systemImage: "rectangle.on.rectangle") { model.mirror.start(.screen, on: device) }
            Button("Take Screenshot", systemImage: "camera.viewfinder") { model.takeScreenshot() }
            Button("Lock or Wake", systemImage: "lock") { model.sendKey(26) }
            Button("Send Files…", systemImage: "square.and.arrow.up") { model.sendFilesToPhone() }
            Divider()
            if let adb = model.adb {
                if device.isUSB && !device.isWireless {
                    Button("Switch to Wi‑Fi", systemImage: "wifi") { model.pairing.switchToWiFi(device, adb: adb) }
                        .disabled(device.info.wifiIP == nil)
                }
                if device.isWireless {
                    Button("Disconnect Wi‑Fi", systemImage: "wifi.slash") { model.pairing.disconnectWireless(device, adb: adb) }
                }
            }
            Button("Restart Connection", systemImage: "arrow.clockwise") { model.devices.restartServer() }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }
}

/// Collapsible quick controls for the phone: round glass buttons.
struct QuickControls: View {
    @Environment(AppModel.self) private var model
    @AppStorage("sidebar.quickControlsExpanded") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.smooth(duration: 0.25)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text("Quick Controls").font(.callout.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded, let device = model.device {
                GlassGroup(spacing: 6) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                        control("rectangle.on.rectangle", "Mirror Screen") { model.mirror.start(.screen, on: device) }
                        control("camera.viewfinder", "Take Screenshot") { model.takeScreenshot() }
                        control("lock", "Lock or Wake") { model.sendKey(26) }
                        control("square.and.arrow.up", "Send Files…") { model.sendFilesToPhone() }
                        control("playpause.fill", "Play or Pause") { model.sendKey(85) }
                        control("forward.fill", "Next") { model.sendKey(87) }
                        control("speaker.wave.1.fill", "Volume Down") { model.sendKey(25) }
                        control("speaker.wave.3.fill", "Volume Up") { model.sendKey(24) }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func control(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Circle(), interactive: true)
        .help(help)
    }
}

// MARK: - Toasts

struct ToastOverlay: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if let toast = model.toast {
                HStack(spacing: 10) {
                    Image(systemName: toast.symbol)
                        .font(.title3)
                        .foregroundStyle(toast.isError ? Color.orange : Color.accentColor)
                    Text(toast.message)
                        .font(.callout.weight(.medium))
                        .lineLimit(2)
                    if let url = toast.revealURL {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .buttonStyle(.link)
                        .font(.callout.weight(.medium))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassBackground(in: Capsule())
                .padding(.bottom, 28)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.toast)
    }
}

// MARK: - Transfers

struct TransfersButton: View {
    @Environment(AppModel.self) private var model
    @State private var isShowing = false

    var body: some View {
        let transfers = model.transfers
        if !transfers.transfers.isEmpty {
            Button {
                isShowing.toggle()
            } label: {
                if transfers.hasActive {
                    ProgressView(value: transfers.overallProgress ?? 0.02)
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.down.circle")
                }
            }
            .help("Transfers")
            .popover(isPresented: $isShowing, arrowEdge: .bottom) {
                TransfersPopover()
            }
        }
    }
}

struct TransfersPopover: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Transfers").font(.headline)
                Spacer()
                Button("Clear") { model.transfers.clearFinished() }
                    .buttonStyle(.link)
                    .disabled(model.transfers.transfers.allSatisfy(\.isActive))
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.transfers.transfers) { transfer in
                        TransferRow(transfer: transfer)
                        Divider().padding(.leading, 54)
                    }
                }
            }
            .frame(maxHeight: 360)
        }
        .frame(width: 360)
    }
}

struct TransferRow: View {
    @Environment(AppModel.self) private var model
    let transfer: Transfer

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: symbol, color: color, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(transfer.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if transfer.state == .running {
                    if let progress = transfer.progress {
                        ProgressView(value: progress).controlSize(.small)
                    } else {
                        ProgressView().progressViewStyle(.linear).controlSize(.small)
                    }
                }
                Text(transfer.statusText)
                    .font(.caption)
                    .foregroundStyle(isFailure ? Color.red : Color.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if transfer.isActive {
                Button { model.transfers.cancel(transfer) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Cancel")
            } else if transfer.state == .finished, transfer.direction == .download, let url = transfer.destination {
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    Image(systemName: "magnifyingglass.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Show in Finder")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var isFailure: Bool {
        if case .failed = transfer.state { return true }
        return false
    }

    private var symbol: String {
        switch transfer.direction {
        case .download: "arrow.down"
        case .upload: "arrow.up"
        case .install: "shippingbox.fill"
        }
    }

    private var color: Color {
        if isFailure { return .red }
        switch transfer.direction {
        case .download: return .blue
        case .upload: return .green
        case .install: return .orange
        }
    }
}

/// Diagnostics (`-layoutDebug YES`): logs window and content sizes to stderr.
private struct LayoutProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        guard UserDefaults.standard.bool(forKey: "layoutDebug") else { return view }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak view] _ in
            guard let window = view?.window, let content = window.contentView else { return }
            FileHandle.standardError.write(Data("LAYOUT window=\(window.frame.size) content=\(content.frame)\n".utf8))
            func walk(_ v: NSView, _ depth: Int) {
                if let scroll = v as? NSScrollView {
                    let r = v.convert(v.bounds, to: nil)
                    FileHandle.standardError.write(Data("LAYOUT scroll depth=\(depth) frameInWindow=\(r.integral) visibleOrigin=\(scroll.documentVisibleRect.origin) docHeight=\(scroll.documentView?.frame.height ?? -1) insets=\(scroll.contentInsets.top)\n".utf8))
                }
                for sub in v.subviews { walk(sub, depth + 1) }
            }
            walk(window.contentView?.superview ?? content, 0)
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
