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
        .relayBackground()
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

    var body: some View {
        let selection = Binding<SidebarItem?>(
            get: { model.sidebar },
            set: { model.select($0) }
        )
        List(selection: selection) {
            Section("Phone") {
                Label("Overview", systemImage: "rectangle.grid.2x2").tag(SidebarItem.overview)
                Label("Mirroring", systemImage: "rectangle.on.rectangle").tag(SidebarItem.mirroring)
                Label("Apps", systemImage: "square.grid.3x3.fill").tag(SidebarItem.apps)
                Label("Photos", systemImage: "photo.on.rectangle.angled").tag(SidebarItem.photos)
            }
            Section("Continuity") {
                Label("Messages", systemImage: "message.fill")
                    .badge(model.continuity.recentUnreadCount)
                    .tag(SidebarItem.messages)
                Label("Calls", systemImage: "phone.fill")
                    .tag(SidebarItem.calls)
                Label("Notifications", systemImage: "bell.badge.fill")
                    .badge(model.continuity.notifications.count)
                    .tag(SidebarItem.notifications)
            }
            Section("Locations") {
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
            DeviceHeader()
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 8)
        }
    }
}

struct DeviceHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let device = model.device
        HStack(spacing: 10) {
            IconBadge(symbol: "smartphone", color: device == nil ? .gray : .green, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(device?.name ?? "No Phone")
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if let device {
                        Image(systemName: device.connectionSymbol)
                        Text(device.connectionLabel)
                        if let battery = device.info.battery {
                            Text("·")
                            Text("\(battery.level)%")
                                .contentTransition(.numericText())
                            if battery.isCharging {
                                Image(systemName: "bolt.fill").foregroundStyle(.green)
                            }
                        }
                    } else {
                        Text(model.devices.pending.isEmpty ? "Not connected" : "Waiting for approval")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if model.devices.devices.count > 1 {
                Menu {
                    ForEach(model.devices.devices) { other in
                        Button {
                            model.devices.selectedID = other.id
                        } label: {
                            if other.id == device?.id {
                                Label(other.name, systemImage: "checkmark")
                            } else {
                                Text(other.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Switch phone")
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        .animation(.smooth, value: device)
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
                    ZStack {
                        RingGauge(value: transfers.overallProgress ?? 0.02, tint: .accentColor, lineWidth: 2.5)
                            .frame(width: 17, height: 17)
                        Image(systemName: "arrow.down")
                            .font(.system(size: 8, weight: .bold))
                    }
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
