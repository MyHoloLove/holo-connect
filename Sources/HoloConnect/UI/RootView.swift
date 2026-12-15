import AppKit
import QuickLook
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    /// Space kept clear for the navigation rail.
    static let leadingInset: CGFloat = 20 + Rail.width + 16

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            Style.canvas.movesWindow()
            DetailRouter()
                .padding(.top, PageHeaderMetrics.top)
                .padding(.leading, Self.leadingInset)
            Rail()
                .padding(.leading, 20)
                .padding(.top, PageHeaderMetrics.top + PageHeaderMetrics.height + PageHeaderMetrics.gap)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Island()
                .padding(.top, 14)
        }
        .foregroundStyle(Style.black)
        .tint(Style.black)
        .redacted(reason: Preferences.hidesPersonal ? .privacy : [])
        .background(WindowChrome())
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
            } else if model.sidebar == .wireless {
                // One view with or without a phone, so pairing carries on as it connects.
                WirelessView(device: model.device)
            } else if let device = model.device {
                content(for: device)
            } else if !model.devices.hasPolled {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let pending = model.devices.pending.first(where: { !$0.isWireless || $0.state == .unauthorized }) {
                AuthorizeView(listing: pending)
            } else {
                ConnectPhoneView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func content(for device: Device) -> some View {
        switch model.sidebar ?? .overview {
        case .overview: OverviewView(device: device)
        case .mirroring: MirrorView(device: device)
        case .apps: AppsView(device: device)
        case .photos: PhotosView(device: device)
        case .wireless: EmptyView() // shown above
        case .location: FilesView(device: device)
        case .messages: MessagesView(device: device)
        case .calls: CallsView(device: device)
        case .notifications: NotificationsView(device: device)
        }
    }
}

// MARK: - Transfers

struct TransfersPopover: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Transfers").heading(17)
                Spacer()
                Button("Clear") { model.transfers.clearFinished() }
                    .buttonStyle(CapsuleStyle())
                    .controlSize(.small)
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
            IconBadge(symbol: symbol, color: isFailure ? Style.red : Style.black, size: 30)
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
}

/// Gives the window the modern rounded shape and roomy window buttons that come with a toolbar,
/// with nothing drawn in it.
private struct WindowChrome: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            let toolbar = NSToolbar(identifier: "holo.chrome")
            toolbar.showsBaselineSeparator = false
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // Diagnostics: `-windowSize 1080x700` (not remembered).
            if let size = UserDefaults.standard.string(forKey: "windowSize")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                window.setFrameAutosaveName("")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { window.setContentSize(NSSize(width: size[0], height: size[1])) }
            }
        }
    }
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private extension View {
    /// Dragging this view moves the window (the title bar area always does).
    @ViewBuilder
    func movesWindow() -> some View {
        if #available(macOS 15.0, *) { gesture(WindowDragGesture()) } else { self }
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
            // What gets a click near the top of the window, where a title bar would be.
            for y in [20.0, 35, 48, 63] as [CGFloat] {
                for x in [120.0, window.frame.width / 2, window.frame.width - 60] as [CGFloat] {
                    let hit = window.contentView?.superview?.hitTest(NSPoint(x: x, y: window.frame.height - y))
                    FileHandle.standardError.write(Data("LAYOUT hit x=\(Int(x)) y=\(Int(y)) \(hit.map { String(describing: type(of: $0)) } ?? "nil") movesWindow=\(hit?.mouseDownCanMoveWindow ?? false)\n".utf8))
                }
            }
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
