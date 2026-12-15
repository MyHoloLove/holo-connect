import AppKit
import SwiftUI

/// The phone at a glance: itself, live, and a day of its life in cards.
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @State private var dropTargeted = false
    @State private var showLink = false
    @State private var showDetails = false
    @State private var linkText = ""

    private var insights: PhoneInsights { model.insights.current }
    private var isMirroring: Bool { model.mirror.isMirroringScreen(device.id) }
    private var isAsleep: Bool { model.phoneIsAsleep }

    var body: some View {
        VStack(spacing: 22) {
            header
            GeometryReader { geo in
                let height = max(geo.size.height, 548)
                ScrollView {
                    bento(CGSize(width: geo.size.width, height: height)).frame(height: height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
            }
        }
        .screenMargins()
        .overlay { if dropTargeted { DropCurtain(symbol: "arrow.down", title: "Drop to send to \(device.name)").screenMargins() } }
        .animation(.move, value: dropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            model.sendFilesToPhone(files)
            return true
        } isTargeted: { dropTargeted = $0 }
        .navigationTitle("Overview")
        .task(id: device.serial) { await livePreview() }
        .task(id: device.serial) {
            if let adb = model.adb { await model.insights.watch(device, adb: adb) }
        }
        .task(id: device.id) {
            if let adb = model.adb { model.apps.load(device, adb: adb) } // app names and icons
            if model.continuity.callLog.isEmpty { await model.continuity.refreshCallLog() }
        }
    }

    private func livePreview() async {
        while !Task.isCancelled {
            if NSApp.isActive || model.phoneScreen == nil { await model.refreshPhoneScreen() }
            try? await Task.sleep(for: .seconds(2.5))
        }
    }

    private func bento(_ size: CGSize) -> some View {
        let gap = Style.gap
        let phone = min(400, max(250, size.width * 0.252))
        let rest = size.width - phone - gap
        let top = (size.height - gap) * 0.465
        let side = rest * 0.335
        return HStack(spacing: gap) {
            phoneCard(width: phone, height: size.height)
            VStack(spacing: gap) {
                HStack(spacing: gap) {
                    batteryCard
                    screenTimeCard.frame(width: side)
                }
                .frame(height: top)
                HStack(spacing: gap) {
                    messagesCard.frame(maxWidth: .infinity)
                    VStack(spacing: gap) {
                        storageCard
                        musicCard
                    }
                    .frame(maxWidth: .infinity)
                    latestCard.frame(width: side)
                }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        PageHeader(title: device.name, status: (facts, Style.green), beside: AnyView(PhoneSwitcher())) {
            CircleButton(symbol: "camera.viewfinder", help: "Take a screenshot of your phone") { model.takeScreenshot() }
            CircleButton(symbol: "link", help: "Open a link on your phone") {
                linkText = Self.clipboardLink() ?? ""
                showLink = true
            }
            .popover(isPresented: $showLink, arrowEdge: .bottom) { linkPopover }
            CircleButton(symbol: isAsleep ? "sun.max" : "lock", help: isAsleep ? "Wake your phone" : "Lock your phone") {
                model.sendKey(26)
                Task { try? await Task.sleep(for: .milliseconds(700)); await model.refreshPhoneScreen() }
            }
            Button { model.sendFilesToPhone() } label: { Label("Send Files", systemImage: "plus") }
                .prominentStyle()
                .help("Copy files to your phone’s Downloads folder. You can also drop them anywhere here.")
        }
    }

    private var facts: String {
        var parts: [String] = []
        if !device.info.maker.isEmpty { parts.append(device.info.maker) }
        if !device.info.androidVersion.isEmpty { parts.append("Android \(device.info.androidVersion)") }
        var link = device.isUSB && device.isWireless ? "USB and Wi‑Fi" : device.connectionLabel
        if device.isWireless, let speed = insights.linkSpeed { link += " at \(speed) Mbps" }
        parts.append(link)
        return parts.joined(separator: ", ")
    }

    private var linkPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open a link on \(device.name)").heading(16)
            TextField("https://", text: $linkText)
                .fieldStyle()
                .frame(width: 320)
                .onSubmit(sendLink)
            HStack {
                Spacer()
                Button("Cancel") { showLink = false }.glassStyle()
                Button("Open on Phone", action: sendLink)
                    .prominentStyle()
                    .keyboardShortcut(.defaultAction)
                    .disabled(linkText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18)
    }

    private func sendLink() {
        model.openOnPhone(linkText)
        showLink = false
    }

    private static func clipboardLink() -> String? {
        guard let string = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              string.count < 2000, string.hasPrefix("http") else { return nil }
        return string
    }

    // MARK: Phone

    /// The phone stands in a lavender card, its feet behind a sheet of frosted glass.
    private func phoneCard(width: CGFloat, height: CGFloat) -> some View {
        let sheet: CGFloat = 158
        let room = height - sheet - 64 + 66 // it may sink this far behind the glass
        let phoneWidth = min(width * 0.7, room * device.info.aspectRatio)
        return ZStack(alignment: .top) {
            PhoneHero(device: device, screen: model.phoneScreen, isAsleep: isAsleep, width: phoneWidth) {
                model.mirror.start(.screen, on: device)
            }
            .padding(.top, 64)
            VStack(spacing: 0) {
                CardHeader(title: isAsleep ? "Asleep" : "Live") {
                    CircleButton(symbol: "info", help: "About this phone", size: 36, tone: .clear) { showDetails = true }
                        .background(Style.card.opacity(0.7), in: Circle())
                        .popover(isPresented: $showDetails, arrowEdge: .bottom) { PhonePopover(device: device) { showDetails = false } }
                }
                .padding(.leading, 22).padding(.trailing, 16).padding(.top, 16)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(isMirroring ? "On your Mac" : "Use it from here").heading(19)
                        Spacer(minLength: 4)
                        if isMirroring { Tag(text: "Mirroring", tone: .lime) }
                    }
                    Text("See and control your phone").font(.system(size: 12)).opacity(0.6).lineLimit(1)
                    Spacer(minLength: 0)
                    if isMirroring {
                        ArrowButton(title: "Stop Mirroring", symbol: "stop.fill") {
                            model.mirror.sessions(for: device.id).filter { $0.kind == .screen }.forEach(model.mirror.stop)
                        }
                    } else {
                        ArrowButton(title: "Mirror Screen") { model.mirror.start(.screen, on: device) }
                            .disabled(!model.toolchain.hasScrcpy)
                    }
                }
                .padding(16)
                .padding(.horizontal, 4)
                .frame(height: sheet)
                .background {
                    RoundedRectangle(cornerRadius: Style.radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: Style.radius, style: .continuous)
                                .fill(Style.lavender.opacity(0.45))
                        }
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
        .card(.lavender)
    }

    // MARK: Battery

    private var batteryCard: some View {
        let day = DateInterval(start: Date().addingTimeInterval(-86_400), end: Date())
        let use = insights.screenOnSeconds(in: day)
        let charging = Self.chargingSeconds(insights.battery, in: day)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Battery").heading(19)
                    HStack(alignment: .center, spacing: 10) {
                        BigNumber("\(device.info.battery?.level ?? 0)", "%", size: 46)
                        if device.info.battery?.isCharging == true { Tag(symbol: "bolt.fill", text: "Charging", tone: .lime) }
                    }
                }
                Spacer(minLength: 12)
                HStack(alignment: .top, spacing: 17) {
                    LegendStat(color: Style.gold, title: "In use", value: BigNumber(duration: use, size: 21))
                    LegendStat(color: Style.teal, title: "Charging", value: BigNumber(duration: charging, size: 21))
                    LegendStat(color: Style.violet, title: "Idle", value: BigNumber(duration: max(0, 86_400 - use - charging), size: 21))
                }
                .padding(.top, 3)
            }
            DayBarcode(insights: insights)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .card(.night)
    }

    private static func chargingSeconds(_ samples: [PhoneInsights.BatterySample], in day: DateInterval) -> TimeInterval {
        var total = 0.0
        for (index, sample) in samples.enumerated() where sample.charging {
            let end = index + 1 < samples.count ? samples[index + 1].date : day.end
            guard end > sample.date else { continue }
            total += DateInterval(start: sample.date, end: end).intersection(with: day)?.duration ?? 0
        }
        return total
    }

    // MARK: Screen time

    private var screenTimeCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Screen time") {
                if let pickups = insights.pickups {
                    // Steps aside when the card is narrow.
                    ViewThatFits(in: .horizontal) {
                        Text("\(pickups) pickups").font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(Style.card.opacity(0.6), in: Capsule())
                        Color.clear.frame(width: 1, height: 24)
                    }
                }
            }
            BigNumber(duration: insights.screenTime ?? 0, size: 46).padding(.top, 6)
            Spacer(minLength: 8)
            HourDots(insights: insights, color: Color(light: 0x14532F, dark: 0x8FE3B8))
                .frame(height: 58)
            Spacer(minLength: 10)
            HStack(spacing: 10) {
                HStack(spacing: -9) {
                    // With personal details hidden, the order doesn't give away which is used most.
                    let shown = Preferences.hidesPersonal ? insights.apps.prefix(4).sorted { $0.package < $1.package } : Array(insights.apps.prefix(4))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, app in
                        PackageIcon(package: app.package, device: device, size: 32)
                            .padding(2)
                            .background(Style.mint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .zIndex(Double(-index))
                            .help("\(appName(app.package)), \(Self.spoken(app.seconds))")
                    }
                }
                if let first = insights.apps.first {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(appName(first.package)).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Text(Self.spoken(first.seconds)).font(.system(size: 11.5)).opacity(0.6).monospacedDigit()
                    }
                    .privacySensitive()
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 22).padding(.trailing, 18).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card(.mint)
    }

    private func appName(_ package: String) -> String {
        if let app = model.apps.apps.first(where: { $0.package == package }), app.hasRealName { return app.name }
        return model.appIcons.cached(package)?.label ?? AppNaming.name(for: package)
    }

    private static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    // MARK: Messages

    private var messagesCard: some View {
        let days = week
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Messages") {
                CircleButton(symbol: "arrow.up.right", help: "Open Messages", size: 36, tone: .soft) { model.select(.messages) }
            }
            Text("Received this week").caption().padding(.top, 2)
            HStack(alignment: .center, spacing: 10) {
                BigNumber("\(days.reduce(0) { $0 + $1.count })")
                if model.continuity.recentUnreadCount > 0 { Tag(text: "\(model.continuity.recentUnreadCount) unread") }
            }
            .padding(.top, 2)
            WeekBars(days: days, unit: "messages").padding(.top, 6)
        }
        .padding(.leading, 22).padding(.trailing, 16).padding(.vertical, 16)
        .frame(maxHeight: .infinity)
        .card()
    }

    private var week: [(date: Date, count: Int)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var counts: [Date: Int] = [:]
        let earliest = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        for conversation in model.continuity.conversations {
            for message in conversation.messages where message.isIncoming && message.date >= earliest {
                counts[calendar.startOfDay(for: message.date), default: 0] += 1
            }
        }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - 6, to: today) }.map { ($0, counts[$0] ?? 0) }
    }

    // MARK: Storage

    private var storageCard: some View {
        let free = Format.bytes(device.info.storage?.available ?? 0).split(separator: " ").map(String.init)
        let used = Double(max(1, insights.storage.reduce(0) { $0 + $1.bytes }))
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Storage") {
                CircleButton(symbol: "arrow.up.right", help: "Open Files", size: 36, tone: .soft) { model.select(.location(.internalStorage)) }
            }
            BigNumber(Self.short(free.first ?? "0"), "\(free.count > 1 ? free[1] : "") free", size: 34).padding(.top, -4)
            ShareBars(items: insights.storage.prefix(4).map { ($0.title, Double($0.bytes) / used, Format.bytes($0.bytes)) })
                .padding(.top, 10)
        }
        .padding(.leading, 22).padding(.trailing, 16).padding(.top, 16).padding(.bottom, 16)
        .frame(maxHeight: .infinity)
        .card()
    }

    /// "20.49" is "20.5" at this size.
    private static func short(_ number: String) -> String {
        Double(number).map { $0 >= 100 ? String(Int($0.rounded())) : String(format: "%g", ($0 * 10).rounded() / 10) } ?? number
    }

    // MARK: Music

    private var musicCard: some View {
        let song = insights.nowPlaying
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(song?.title ?? "Nothing playing").font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(song.map { $0.artist.isEmpty ? "On your phone" : $0.artist } ?? "On your phone").caption().lineLimit(1)
            }
            Spacer(minLength: 8)
            CircleButton(symbol: "backward.fill", help: "Previous", size: 32, tone: .clear) { media(88) }
            Button { media(85) } label: {
                Image(systemName: song?.isPlaying == true ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Style.onLime)
                    .frame(width: 44, height: 44)
                    .background(Style.lime, in: Circle())
            }
            .buttonStyle(PressStyle())
            .help(song?.isPlaying == true ? "Pause" : "Play")
            CircleButton(symbol: "forward.fill", help: "Next", size: 32, tone: .clear) { media(87) }
        }
        .padding(.leading, 22).padding(.trailing, 12)
        .frame(height: 78)
        .foregroundStyle(.white)
        .card(.night)
        .contextMenu {
            Button("Volume Up") { model.sendKey(24) }
            Button("Volume Down") { model.sendKey(25) }
        }
    }

    private func media(_ key: Int) {
        model.sendKey(key)
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            if let adb = model.adb { await model.insights.refreshNow(device, adb: adb) }
        }
    }

    // MARK: Latest

    private struct Event: Identifiable {
        enum Picture { case app(String), person(String) }
        let id: String
        let picture: Picture
        let title: String
        let text: String
        let date: Date
        let destination: SidebarItem
    }

    private var events: [Event] {
        let continuity = model.continuity
        var list = continuity.notifications.map {
            Event(id: $0.key, picture: .app($0.package), title: $0.title, text: $0.text.isEmpty ? appName($0.package) : $0.text, date: $0.firstSeen, destination: .notifications)
        }
        list += continuity.conversations.prefix(4).compactMap { conversation in
            conversation.last.map { Event(id: "sms-\(conversation.id)", picture: .person(conversation.title), title: conversation.title, text: $0.body, date: $0.date, destination: .messages) }
        }
        list += continuity.callLog.prefix(3).map {
            Event(id: "call-\($0.id)", picture: .person($0.title), title: $0.title, text: Self.callWord($0.kind), date: $0.date, destination: .calls)
        }
        return list.sorted { $0.date > $1.date }
    }

    private var latestCard: some View {
        GeometryReader { geo in
            let rows = max(1, Int((geo.size.height - 72) / 62))
            VStack(alignment: .leading, spacing: 6) {
                CardHeader(title: "Latest") {
                    CircleButton(symbol: "bell", help: "Open Notifications", size: 36, tone: .soft) { model.select(.notifications) }
                }
                .padding(.leading, 8)
                .padding(.bottom, 4)
                if events.isEmpty {
                    Text("Messages, calls and notifications from your phone show up here.").caption().padding(.leading, 8)
                }
                ForEach(events.prefix(rows)) { event in
                    EventRow(title: event.title, text: event.text, date: event.date, action: { model.select(event.destination) }) {
                        switch event.picture {
                        case .app(let package): PackageIcon(package: package, device: device, size: 34)
                        case .person(let name): ContactAvatar(name: name, size: 34)
                        }
                    }
                    .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.top, 16)
        }
        .animation(.move, value: events.map(\.id))
        .card()
    }

    private static func callWord(_ kind: CallRecord.Kind) -> String {
        switch kind {
        case .incoming: "Incoming call"
        case .outgoing: "Outgoing call"
        case .missed: "Missed call"
        case .rejected: "Declined call"
        case .blocked: "Blocked call"
        default: "Call"
        }
    }
}

/// One thing that happened on the phone, in a soft row.
struct EventRow<Picture: View>: View {
    let title: String
    let text: String
    let date: Date
    let action: () -> Void
    @ViewBuilder var picture: Picture
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                picture
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).privacySensitive()
                        Spacer(minLength: 2)
                        Text(MessageDates.short(date)).font(.system(size: 10.5)).foregroundStyle(Style.secondary).lineLimit(1).fixedSize()
                    }
                    Text(text.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 11.5)).foregroundStyle(Style.secondary).lineLimit(1).privacySensitive()
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 56)
            .background(hovering ? Style.pill : Style.soft, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

/// An app's real icon by package name, loaded from the phone when needed.
struct PackageIcon: View {
    @Environment(AppModel.self) private var model
    let package: String
    let device: Device
    var size: CGFloat = 38
    @State private var icon: AppIcon?

    var body: some View {
        AppIconView(app: model.apps.apps.first { $0.package == package } ?? AndroidApp(package: package, isSystem: false), size: size, icon: icon)
            .task(id: "\(package)-\(model.apps.apkPaths.count)") {
                if let cached = model.appIcons.cached(package) { icon = cached; return }
                guard let apks = model.apps.apkPaths[package] else { return }
                icon = await model.appIcons.icon(package: package, serial: device.serial, apks: apks)
            }
    }
}
