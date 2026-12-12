import AppKit
import SwiftUI

/// Where the desktop launcher gets its apps and icons from.
@MainActor
struct MirrorLauncherContext {
    let library: AppLibrary
    let icons: AppIconLoader
    let serial: String
}

/// A Launchpad-style grid shown over the virtual display. Some phones (e.g. Xiaomi
/// HyperOS) leave a new display completely empty, so holo.connect supplies the launcher.
struct MirrorLauncherView: View {
    let chrome: MirrorChromeModel
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        let library = chrome.launcher?.library
        let apps = (library?.apps ?? []).filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.package.localizedCaseInsensitiveContains(search)
        }
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.35))
                .contentShape(Rectangle())
                .onTapGesture { chrome.launcherVisible = false }

            VStack(spacing: 26) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $search)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onSubmit { if let first = apps.first { chrome.openApp(first) } }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(width: 240)
                .glassBackground(in: Capsule())

                if apps.isEmpty {
                    Spacer()
                    if library?.isLoading ?? true {
                        ProgressView().controlSize(.large)
                    } else {
                        Text(search.isEmpty ? "No apps found" : "No apps match “\(search)”")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 124), spacing: 14)], spacing: 26) {
                            ForEach(apps) { app in
                                LauncherTile(app: app, chrome: chrome)
                                    .onTapGesture { chrome.openApp(app) }
                            }
                        }
                        .padding(.horizontal, 48)
                        .padding(.bottom, 90)
                    }
                    .scrollIndicators(.never)
                }
            }
            .padding(.top, 64)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onExitCommand { chrome.launcherVisible = false }
    }
}

struct LauncherTile: View {
    let app: AndroidApp
    let chrome: MirrorChromeModel
    @State private var icon: AppIcon?
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 8) {
            AppIconView(app: app, size: 64, icon: icon)
                .scaleEffect(hovering ? 1.08 : 1)
            Text(app.hasRealName ? app.name : (icon?.label ?? app.name))
                .font(.callout)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
        }
        .frame(width: 104)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.spring(response: 0.28, dampingFraction: 0.65)) { hovering = h } }
        .task(id: app.package) { icon = await chrome.loadIcon(for: app) }
    }
}

/// A macOS-style Dock: the app grid plus the apps opened in this window.
struct MirrorDockView: View {
    let chrome: MirrorChromeModel

    var body: some View {
        HStack(spacing: 8) {
            DockButton(help: "All Apps") {
                chrome.launcherVisible.toggle()
            } label: {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.35), Color(white: 0.18)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 46, height: 46)
                    .overlay(Image(systemName: "square.grid.3x3.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white))
            }
            if !chrome.recentApps.isEmpty {
                Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 38).padding(.horizontal, 4)
                ForEach(chrome.recentApps) { app in
                    DockAppButton(app: app, chrome: chrome)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassBackground(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
        .opacity(chrome.dockVisible ? 1 : 0)
        .offset(y: chrome.dockVisible ? 0 : 14)
        .padding(12)
    }
}

private struct DockAppButton: View {
    let app: AndroidApp
    let chrome: MirrorChromeModel
    @State private var icon: AppIcon?

    var body: some View {
        DockButton(help: app.hasRealName ? app.name : (icon?.label ?? app.name)) {
            chrome.openApp(app)
        } label: {
            AppIconView(app: app, size: 46, icon: icon)
        }
        .task(id: app.package) { icon = await chrome.loadIcon(for: app) }
    }
}

private struct DockButton<Label: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label
                .scaleEffect(hovering ? 1.18 : 1, anchor: .bottom)
                .offset(y: hovering ? -4 : 0)
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { hovering = h } }
    }
}

extension MirrorChromeModel {
    func loadIcon(for app: AndroidApp) async -> AppIcon? {
        guard let launcher else { return nil }
        if let cached = launcher.icons.cached(app.package) { return cached }
        guard let apks = launcher.library.apkPaths[app.package] else { return nil }
        return await launcher.icons.icon(package: app.package, serial: launcher.serial, apks: apks)
    }
}
