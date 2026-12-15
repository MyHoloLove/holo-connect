import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppsView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @AppStorage("apps.showSystem") private var showSystem = false
    @State private var search = UserDefaults.standard.string(forKey: "startSearch") ?? ""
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
        VStack(spacing: 14) {
            PageHeader(title: "Apps",
                       subtitle: library.apps.isEmpty ? "Loading from \(device.name)…" : "\(apps.count) on \(device.name)") {
                PillPicker(selection: $showSystem, options: [(false, "Downloaded", nil), (true, "All", nil)])
                SearchField(text: $search, prompt: "Search Apps")
                    .frame(width: 180)
                Button { chooseAPK() } label: {
                    Label("Install APK", systemImage: "plus")
                }
                .prominentStyle()
                .help("Install an APK file on your phone")
            }
            .padding(.bottom, PageHeaderMetrics.gap - 14)
        Group {
            if library.isLoading && library.apps.isEmpty {
                SkeletonGrid(minimum: 112, spacing: 10, named: true).padding(18)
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
        .card()
        }
        .screenMargins()
        .navigationTitle("Apps")
        .overlay(alignment: .bottom) {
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
        .overlay { if isDropTargeted { DropCurtain(symbol: "shippingbox.fill", title: "Install on \(device.name)") } }
        .animation(.move, value: isDropTargeted)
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 136), spacing: 10)], spacing: 10) {
                ForEach(apps) { app in
                    AppTile(app: app, device: device, isSelected: selectedID == app.id)
                        .onTapGesture(count: 2) { openPreferred(app) }
                        .onTapGesture { selectedID = selectedID == app.id ? nil : app.id }
                        .contextMenu { menu(for: app) }
                }
            }
            .padding(18)
            .padding(.bottom, selected == nil ? 0 : 80)
        }
        .softEdges()
        .contextMenu { Button("Refresh") { reload() } }
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { selectedID = nil }
        }
    }

    private func actionBar(for app: AndroidApp) -> some View {
        let icon = model.appIcons.cached(app.package)
        return HStack(spacing: 10) {
            AppIconView(app: app, size: 36, icon: icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.hasRealName ? app.name : (icon?.label ?? app.name)).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(app.package).font(.system(size: 11)).opacity(0.5).lineLimit(1)
            }
            .frame(maxWidth: 210, alignment: .leading)
            .fixedSize()
            .padding(.trailing, 14)
            Menu {
                menu(for: app)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium)).frame(width: 40, height: 40)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            Button { model.launch(app) } label: { Text("Open on Phone").padding(.horizontal, 2) }
                .buttonStyle(CapsuleStyle(tone: .veil))
            Button {
                model.mirror.start(.app(package: app.package, name: app.name), on: device)
            } label: { Label("Open in Window", systemImage: "macwindow") }
            .buttonStyle(CapsuleStyle(tone: .lime))
            .disabled(!canOpenInWindow)
            .help(canOpenInWindow ? "Run this app in its own window on your Mac" : "Needs Android 10+ and scrcpy 3 or later")
        }
        .controlSize(.large)
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: 60)
        .foregroundStyle(.white)
        .card(.night, radius: 30)
        .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
        .padding(.bottom, 44)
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
        VStack(spacing: 10) {
            AppIconView(app: app, size: 68, icon: icon)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .id(icon?.image == nil ? "monogram" : "icon")
                .scaleEffect(hovering ? 1.1 : 1)
                .offset(y: hovering ? -3 : 0)
            Text(displayName)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            if isSelected {
                shape.fill(Style.soft).overlay { shape.strokeBorder(Style.black, lineWidth: 1.5) }
            } else if hovering {
                shape.fill(Style.soft)
            }
        }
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
