import SwiftUI

struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @State private var search = ""
    @State private var appFilter: String?

    private var continuity: ContinuityCenter { model.continuity }

    private var filtered: [PhoneNotification] {
        continuity.notifications.filter { item in
            (appFilter == nil || item.package == appFilter)
                && (search.isEmpty || item.title.localizedCaseInsensitiveContains(search)
                    || item.text.localizedCaseInsensitiveContains(search))
        }
    }

    /// Notifications grouped by app, most recent app first.
    private var groups: [(package: String, items: [PhoneNotification])] {
        var order: [String] = []
        var byPackage: [String: [PhoneNotification]] = [:]
        for item in filtered {
            if byPackage[item.package] == nil { order.append(item.package) }
            byPackage[item.package, default: []].append(item)
        }
        return order.map { ($0, byPackage[$0] ?? []) }
    }

    private var apps: [String] {
        var seen = Set<String>()
        return continuity.notifications.map(\.package).filter { seen.insert($0).inserted }
    }

    var body: some View {
        @Bindable var continuity = model.continuity
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(symbol: "bell.badge.fill", tint: .red, title: "Notifications",
                           subtitle: "From \(device.name)") {
                    HStack(spacing: 10) {
                        Text("Show on Mac").foregroundStyle(.secondary)
                        Toggle("Show on Mac", isOn: $continuity.macNotificationsEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.regular)
                    }
                    .help("Show your phone’s notifications as Mac notifications")
                }
                RowGroup(title: "Recent") {
                    SearchField(text: $search, prompt: "Search")
                        .frame(width: 220)
                    Menu {
                        Button("All Apps") { appFilter = nil }
                        Divider()
                        ForEach(apps, id: \.self) { package in
                            Button(appName(package)) { appFilter = package }
                        }
                    } label: {
                        Text(appFilter.map(appName) ?? "All Apps")
                    }
                    .menuStyle(.button)
                    .glassStyle()
                    .fixedSize()
                    .disabled(apps.isEmpty)
                } content: {
                    if groups.isEmpty {
                        Group {
                            if continuity.notifications.isEmpty {
                                ContentUnavailableView("No Notifications", systemImage: "bell.slash",
                                                       description: Text("New notifications from \(device.name) appear here and on your Mac."))
                            } else {
                                ContentUnavailableView.search(text: search)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(groups, id: \.package) { group in
                                NotificationGroup(package: group.package, items: group.items, device: device)
                            }
                        }
                        .padding(18)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 6)
            .padding(.bottom, 28)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Notifications")
        .navigationSubtitle(device.name)
        .hidesToolbarTitle()
    }

    private func appName(_ package: String) -> String {
        if let app = model.apps.apps.first(where: { $0.package == package }), app.hasRealName { return app.name }
        return model.appIcons.cached(package)?.label ?? AndroidApp(package: package, isSystem: false).name
    }
}

private struct NotificationGroup: View {
    @Environment(AppModel.self) private var model
    let package: String
    let items: [PhoneNotification]
    let device: Device
    @State private var icon: AppIcon?

    private var app: AndroidApp {
        model.apps.apps.first { $0.package == package } ?? AndroidApp(package: package, isSystem: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AppIconView(app: app, size: 22, icon: icon)
                Text(app.hasRealName ? app.name : (icon?.label ?? app.name)).font(.headline)
                Spacer()
                Button("Open") { model.openPhoneApp(package) }
                    .buttonStyle(.link)
            }
            ForEach(items) { item in
                Button { model.openPhoneApp(package) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(item.title).font(.callout.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Text(item.firstSeen, style: .relative).font(.caption).foregroundStyle(.secondary)
                        }
                        if !item.text.isEmpty {
                            Text(item.text).font(.callout).foregroundStyle(.secondary).lineLimit(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Notification platters are Liquid Glass, like Notification Center.
                .glassBackground(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            }
        }
        .task(id: package) {
            if let cached = model.appIcons.cached(package) { icon = cached; return }
            guard let apks = model.apps.apkPaths[package] else { return }
            icon = await model.appIcons.icon(package: package, serial: device.serial, apks: apks)
        }
    }
}
