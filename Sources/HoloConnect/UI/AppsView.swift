import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppsView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @AppStorage("apps.showSystem") private var showSystem = false
    @State private var search = ""
    @State private var selectedID: String?
    @State private var pendingUninstall: AndroidApp?
    @State private var isDropTargeted = false

    private var library: AppLibrary { model.apps }

    private var apps: [AndroidApp] {
        library.apps.filter { app in
            (showSystem || !app.isSystem) &&
                (search.isEmpty || app.name.localizedCaseInsensitiveContains(search) || app.package.localizedCaseInsensitiveContains(search))
        }
    }

    private var selected: AndroidApp? {
        library.apps.first { $0.id == selectedID }
    }

    /// Opening an app in its own Mac window needs scrcpy 3+ and Android 10+.
    private var canOpenInWindow: Bool {
        model.toolchain.supportsVirtualDisplays && device.info.sdk >= 29
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(symbol: "square.grid.3x3.fill", tint: .purple, title: "Apps",
                       subtitle: "\(apps.count) apps on \(device.name)") {
                Picker("Show", selection: $showSystem) {
                    Text("Downloaded").tag(false)
                    Text("All").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Show downloaded apps or all apps")
                SearchField(text: $search, prompt: "Search Apps")
                    .frame(width: 180)
                Button { chooseAPK() } label: {
                    Label("Install APK…", systemImage: "shippingbox")
                        .labelStyle(.iconOnly)
                }
                .glassStyle()
                .help("Install an APK file on your phone")
                Button { reload() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .glassStyle()
                .help("Refresh")
            }
            .padding(.horizontal, 22)
            .padding(.top, 6)
            .padding(.bottom, 12)
        Group {
            if library.isLoading && library.apps.isEmpty {
                ProgressView("Loading Apps…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = library.error, library.apps.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t Load Apps", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { reload() }
                }
            } else if apps.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No Apps" : "No Results",
                                       systemImage: search.isEmpty ? "square.grid.3x3" : "magnifyingglass",
                                       description: Text(search.isEmpty ? "Drag an APK file here to install it." : "No apps match “\(search)”."))
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Apps")
        .navigationSubtitle("\(apps.count) apps")
        .hidesToolbarTitle()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selected {
                actionBar(for: selected)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: selectedID)
        .dropDestination(for: URL.self) { urls, _ in
            let apks = urls.filter { $0.pathExtension.lowercased() == "apk" }
            model.install(apks)
            return !apks.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .overlay { if isDropTargeted { dropOverlay } }
        .task(id: device.id) {
            if let adb = model.adb { library.load(device, adb: adb) }
        }
        .confirmationDialog("Uninstall “\(pendingUninstall?.name ?? "")”?",
                            isPresented: Binding(get: { pendingUninstall != nil }, set: { if !$0 { pendingUninstall = nil } })) {
            Button("Uninstall", role: .destructive) {
                if let app = pendingUninstall { model.uninstall(app) }
                selectedID = nil
            }
        } message: {
            Text("The app and its data will be removed from \(device.name).")
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 124), spacing: 12)], spacing: 22) {
                ForEach(apps) { app in
                    AppTile(app: app, device: device, isSelected: selectedID == app.id)
                        .onTapGesture(count: 2) { openPreferred(app) }
                        .onTapGesture { selectedID = selectedID == app.id ? nil : app.id }
                        .contextMenu { menu(for: app) }
                }
            }
            .padding(24)
            .padding(.bottom, selected == nil ? 0 : 70)
        }
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { selectedID = nil }
        }
    }

    private func actionBar(for app: AndroidApp) -> some View {
        let icon = model.appIcons.cached(app.package)
        return HStack(spacing: 12) {
            AppIconView(app: app, size: 30, icon: icon)
            VStack(alignment: .leading, spacing: 0) {
                Text(app.hasRealName ? app.name : (icon?.label ?? app.name)).font(.headline)
                Text(app.package).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: 220, alignment: .leading)
            Divider().frame(height: 26)
            Button {
                model.mirror.start(.app(package: app.package, name: app.name), on: device)
            } label: {
                Label("Open in Window", systemImage: "macwindow")
            }
            .prominentStyle()
            .disabled(!canOpenInWindow)
            .help(canOpenInWindow ? "Run this app in its own window on your Mac" : "Needs Android 10+ and scrcpy 3 or later")
            Button { model.launch(app) } label: {
                Label("Open on Phone", systemImage: "smartphone")
            }
            .glassStyle()
            Menu {
                menu(for: app)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassBackground(in: Capsule())
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private func menu(for app: AndroidApp) -> some View {
        Button("Open in Window") { model.mirror.start(.app(package: app.package, name: app.name), on: device) }
            .disabled(!canOpenInWindow)
        Button("Open on Phone") { model.launch(app) }
        Divider()
        Button("Show App Info on Phone") {
            Task { try? await model.adb?.openAppInfo(device.serial, package: app.package) }
        }
        Button("Force Stop") {
            Task {
                try? await model.adb?.forceStop(device.serial, package: app.package)
                model.showToast("stop.circle", "Stopped \(app.name)")
            }
        }
        Button("Copy Package Name") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(app.package, forType: .string)
        }
        if !app.isSystem {
            Divider()
            Button("Uninstall…", role: .destructive) { pendingUninstall = app }
        }
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Color.green, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.green.opacity(0.07)))
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "shippingbox.fill").font(.system(size: 40)).foregroundStyle(.green)
                    Text("Install on \(device.name)").font(.title3.weight(.semibold))
                }
                .padding(24)
                .glassBackground(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .padding(12)
            .allowsHitTesting(false)
    }

    private func openPreferred(_ app: AndroidApp) {
        if canOpenInWindow {
            model.mirror.start(.app(package: app.package, name: app.name), on: device)
        } else {
            model.launch(app)
        }
    }

    private func chooseAPK() {
        let panel = NSOpenPanel()
        panel.title = "Install on \(device.name)"
        panel.prompt = "Install"
        panel.allowsMultipleSelection = true
        if let apk = UTType(filenameExtension: "apk") { panel.allowedContentTypes = [apk] }
        if panel.runModal() == .OK { model.install(panel.urls) }
    }

    private func reload() {
        if let adb = model.adb { library.load(device, adb: adb, force: true) }
    }
}

struct AppTile: View {
    @Environment(AppModel.self) private var model
    let app: AndroidApp
    let device: Device
    let isSelected: Bool
    @State private var hovering = false
    @State private var icon: AppIcon?

    private var displayName: String {
        app.hasRealName ? app.name : (icon?.label ?? app.name)
    }

    var body: some View {
        VStack(spacing: 9) {
            AppIconView(app: app, size: 64, icon: icon)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .id(icon?.image == nil ? "monogram" : "icon")
                .scaleEffect(hovering ? 1.07 : 1)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 3)
                            .padding(-5)
                    }
                }
            Text(displayName)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(Capsule().fill(isSelected ? Color.accentColor : Color.clear))
        }
        .frame(width: 108)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) { self.hovering = hovering }
        }
        .help(app.package)
        .task(id: app.package) {
            if let cached = model.appIcons.cached(app.package) {
                icon = cached
                return
            }
            guard let apks = model.apps.apkPaths[app.package] else { return }
            let loaded = await model.appIcons.icon(package: app.package, serial: device.serial, apks: apks)
            withAnimation(.easeOut(duration: 0.25)) { icon = loaded }
        }
    }
}
