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
        VStack(spacing: 16) {
            PageHeader(title: "Notifications", subtitle: continuity.notifications.isEmpty ? "From \(device.name)" : "\(continuity.notifications.count) on \(device.name)") {
                if !continuity.notifications.isEmpty {
                    SearchField(text: $search, prompt: "Search").frame(width: 210)
                }
                HStack(spacing: 10) {
                    Text("Show on Mac").font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Toggle("Show on Mac", isOn: $continuity.macNotificationsEnabled)
                        .toggleStyle(SwitchStyle())
                }
                .padding(.leading, 18).padding(.trailing, 10)
                .frame(height: 40)
                .background(Style.pill, in: Capsule())
                .help("Show your phone’s notifications as Mac notifications")
            }
            .padding(.bottom, PageHeaderMetrics.gap - 16)
            if apps.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        PlaceChip(title: "All", symbol: "tray.full", selected: appFilter == nil) { withAnimation(.move) { appFilter = nil } }
                        ForEach(apps, id: \.self) { package in
                            PlaceChip(title: appName(package), selected: appFilter == package) {
                                withAnimation(.move) { appFilter = appFilter == package ? nil : package }
                            } icon: { PackageIcon(package: package, device: device, size: 20) }
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            if groups.isEmpty {
                if continuity.notifications.isEmpty {
                    EmptyNote(symbol: "bell", title: "All caught up",
                              text: "New notifications from \(device.name) appear here and on your Mac.")
                } else {
                    ContentUnavailableView.search(text: search)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Style.gap) {
                        ForEach(groups, id: \.package) { group in
                            NotificationGroup(package: group.package, items: group.items, device: device)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.never)
            }
        }
        .screenMargins()
        .padding(.bottom, -24)
        .task(id: device.id) {
            if let adb = model.adb { model.apps.load(device, adb: adb) } // app names and icons
        }
        .navigationTitle("Notifications")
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

    private var app: AndroidApp {
        model.apps.apps.first { $0.package == package } ?? AndroidApp(package: package, isSystem: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 11) {
                PackageIcon(package: package, device: device, size: 30)
                Text(app.hasRealName ? app.name : (model.appIcons.cached(package)?.label ?? app.name)).heading(17)
                Spacer()
                CircleButton(symbol: "arrow.up.right", help: "Open on your Mac", size: 34, tone: .soft) { model.openPhoneApp(package) }
            }
            .padding(.leading, 8)
            .padding(.bottom, 6)
            ForEach(items) { item in
                NotificationPlatter(item: item) { model.openPhoneApp(package) }
                    .transition(.opacity)
            }
        }
        .padding(14)
        .card()
        .animation(.move, value: items.map(\.id))
    }
}

private struct NotificationPlatter: View {
    let item: PhoneNotification
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1).privacySensitive()
                    Spacer(minLength: 8)
                    Text(MessageDates.short(item.firstSeen)).font(.system(size: 11.5)).foregroundStyle(Style.secondary).fixedSize()
                }
                if !item.text.isEmpty {
                    Text(item.text).font(.system(size: 13)).foregroundStyle(Style.secondary).lineLimit(5).privacySensitive()
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Style.pill : Style.soft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: hovering)
        .help("Open on your Mac")
    }
}
