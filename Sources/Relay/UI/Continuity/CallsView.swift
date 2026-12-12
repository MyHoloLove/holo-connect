import SwiftUI

struct CallsView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @State private var number = ""
    @State private var tab = "recents"
    @State private var search = ""

    private var continuity: ContinuityCenter { model.continuity }

    var body: some View {
        VStack(spacing: 0) {
            HandsFreeCard(link: continuity.handsFree, phoneName: device.name)
            if !continuity.callState.isIdle { activeCallBanner }
            HStack(spacing: 0) {
                dialPad
                    .frame(width: 330)
                    .frame(maxHeight: .infinity)
                Divider()
                VStack(spacing: 0) {
                    Picker("", selection: $tab) {
                        Text("Recents").tag("recents")
                        Text("Contacts").tag("contacts")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                    .padding(12)
                    if tab == "recents" { recents } else { contactsList }
                }
            }
        }
        .navigationTitle("Calls")
        .navigationSubtitle(device.name)
        .task(id: device.id) {
            if continuity.callLog.isEmpty { await continuity.refreshCallLog() }
        }
    }

    // MARK: Active call

    private var activeCallBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "phone.fill").foregroundStyle(.green)
            switch continuity.callState {
            case .ringing(let number):
                Text("Incoming call from \(continuity.displayName(for: number))").font(.headline)
                Spacer()
                CallCircleButton(symbol: "phone.down.fill", color: .red, help: "Decline", size: 32) { continuity.endCall() }
                CallCircleButton(symbol: "phone.fill", color: .green, help: "Answer", size: 32) { continuity.answerCall() }
            case .active(let number):
                Text(number.isEmpty ? "On a call" : "On a call with \(continuity.displayName(for: number))").font(.headline)
                if let since = continuity.callStartedAt {
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(CallPanelView.duration(context.date.timeIntervalSince(since)))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Spacer()
                CallCircleButton(symbol: "phone.down.fill", color: .red, help: "End Call", size: 32) { continuity.endCall() }
            case .idle:
                EmptyView()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.green.opacity(0.1))
    }

    // MARK: Dial pad

    private static let keys: [(String, String)] = [
        ("1", ""), ("2", "ABC"), ("3", "DEF"), ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
        ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"), ("*", ""), ("0", "+"), ("#", ""),
    ]

    private var matchedContact: PhoneContact? {
        let digits = ContactBook.normalize(number)
        guard digits.count >= 6 else { return nil }
        return continuity.contacts.first { ContactBook.normalize($0.number) == digits }
    }

    private var dialPad: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                TextField("Enter a number", text: $number)
                    .textFieldStyle(.plain)
                    .font(.system(size: 30, weight: .light, design: .rounded))
                    .multilineTextAlignment(.center)
                    .onSubmit(call)
                Text(matchedContact?.name ?? " ").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(74), spacing: 18), count: 3), spacing: 14) {
                ForEach(Self.keys, id: \.0) { key, letters in
                    DialKey(digit: key, letters: letters) { number.append(key) }
                }
            }

            HStack(spacing: 18) {
                Color.clear.frame(width: 74, height: 64)
                CallCircleButton(symbol: "phone.fill", color: .green, help: "Call", size: 64, action: call)
                    .disabled(number.isEmpty)
                Button {
                    if !number.isEmpty { number.removeLast() }
                } label: {
                    Image(systemName: "delete.left.fill").font(.system(size: 22)).foregroundStyle(.secondary)
                        .frame(width: 74, height: 64)
                }
                .buttonStyle(.plain)
                .opacity(number.isEmpty ? 0 : 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 20)
    }

    private func call() {
        guard !number.isEmpty else { return }
        continuity.call(number)
    }

    // MARK: Lists

    private var recents: some View {
        Group {
            if continuity.callLog.isEmpty {
                Spacer()
                if continuity.isLoadingCalls { ProgressView() } else { Text("No Recent Calls").foregroundStyle(.secondary) }
                Spacer()
            } else {
                List(continuity.callLog) { record in
                    CallRecordRow(record: record) { continuity.call(record.number) }
                }
                .listStyle(.inset)
            }
        }
    }

    private var contactsList: some View {
        let filtered = search.isEmpty ? continuity.contacts : continuity.contacts.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.number.contains(search)
        }
        return VStack(spacing: 0) {
            TextField("Search Contacts", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            List(filtered) { contact in
                HStack(spacing: 10) {
                    ContactAvatar(name: contact.name, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(contact.name)
                        Text(contact.number).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { continuity.call(contact.number) } label: { Image(systemName: "phone.fill") }
                        .buttonStyle(.borderless)
                        .help("Call \(contact.name)")
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
    }
}

/// Explains and controls "talk on this Mac" (Bluetooth hands-free).
struct HandsFreeCard: View {
    let link: HandsFreeLink
    let phoneName: String

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: icon, color: color, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            switch link.status {
            case .connecting:
                ProgressView().controlSize(.small)
            case .bluetoothOff, .notPaired, .unavailable:
                Button("Bluetooth Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension")!)
                }
                Button("Try Again") { link.reconnect() }
            case .off:
                Button("Turn On") { link.enabled = true }
            case .connected:
                if let battery = link.battery {
                    Label("\(battery * 20)%", systemImage: "battery.75percent").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(color.opacity(0.08))
    }

    private var title: String {
        switch link.status {
        case .connected: "Calls use this Mac’s microphone and speakers"
        case .connecting: "Connecting to \(phoneName) over Bluetooth…"
        case .bluetoothOff: "Turn on Bluetooth to talk on calls from this Mac"
        case .notPaired: "Pair \(phoneName) with this Mac to talk on calls here"
        case .off: "Talking on calls from this Mac is off"
        case .unavailable: "Couldn’t connect for calls"
        }
    }

    private var detail: String {
        switch link.status {
        case .connected: "Answer or place a call in Relay and talk right here. Move the call back to the phone anytime."
        case .connecting: "This takes a few seconds."
        case .bluetoothOff: "Relay connects to your phone like a headset, the same way Link to Windows does."
        case .notPaired: "Open Bluetooth settings on this Mac, choose \(phoneName), and confirm the code on both devices."
        case .off: "Turn it on to answer and make calls with your Mac’s microphone and speakers."
        case .unavailable(let message): message
        }
    }

    private var icon: String {
        switch link.status {
        case .connected: "laptopcomputer"
        case .connecting: "antenna.radiowaves.left.and.right"
        default: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch link.status {
        case .connected: .green
        case .connecting, .off: .blue
        default: .orange
        }
    }
}

struct DialKey: View {
    let digit: String
    let letters: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(digit).font(.system(size: 28, weight: .regular, design: .rounded))
                Text(letters.isEmpty ? " " : letters).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(width: 64, height: 64)
            .background(Circle().fill(Color.primary.opacity(hovering ? 0.14 : 0.08)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(KeyEquivalent(Character(digit)), modifiers: [])
    }
}

struct CallRecordRow: View {
    let record: CallRecord
    let call: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(record.kind == .missed || record.kind == .rejected ? Color.red : Color.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(record.title)
                    .foregroundStyle(record.kind == .missed ? Color.red : Color.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(MessageDates.short(record.date)).font(.caption).foregroundStyle(.secondary)
            Button(action: call) { Image(systemName: "phone.fill") }
                .buttonStyle(.borderless)
                .opacity(hovering ? 1 : 0.35)
                .help("Call back")
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: call)
    }

    private var symbol: String {
        switch record.kind {
        case .incoming: "phone.arrow.down.left"
        case .outgoing: "phone.arrow.up.right"
        case .missed: "phone.down.fill"
        case .rejected, .blocked: "phone.badge.waveform"
        default: "phone"
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        switch record.kind {
        case .incoming: parts.append("Incoming")
        case .outgoing: parts.append("Outgoing")
        case .missed: parts.append("Missed")
        case .rejected: parts.append("Declined")
        case .blocked: parts.append("Blocked")
        default: break
        }
        if record.duration > 0 { parts.append(Duration.seconds(record.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))) }
        if record.name != nil, !record.number.isEmpty { parts.append(record.number) }
        return parts.joined(separator: " · ")
    }
}
