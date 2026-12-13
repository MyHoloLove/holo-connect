import SwiftUI

struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    private var continuity: ContinuityCenter { model.continuity }

    /// Notifications grouped by app, most recent app first.
    private var groups: [(package: String, items: [PhoneNotification])] {
        var order: [String] = []
        var byPackage: [String: [PhoneNotification]] = [:]
        for item in continuity.notifications {
            if byPackage[item.package] == nil { order.append(item.package) }
            byPackage[item.package, default: []].append(item)
        }
        return order.map { ($0, byPackage[$0] ?? []) }
    }

    var body: some View {
        @Bindable var continuity = model.continuity
        Group {
            if continuity.notifications.isEmpty {
                ContentUnavailableView("No Notifications", systemImage: "bell.slash",
                                       description: Text("New notifications from \(device.name) appear here and on your Mac."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(groups, id: \.package) { group in
                            NotificationGroup(package: group.package, items: group.items, device: device)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("Notifications")
        .navigationSubtitle(device.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $continuity.macNotificationsEnabled) {
                    Label("Show on Mac", systemImage: "bell.badge")
                }
                .toggleStyle(.button)
                .help("Show your phone’s notifications as Mac notifications")
            }
        }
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
