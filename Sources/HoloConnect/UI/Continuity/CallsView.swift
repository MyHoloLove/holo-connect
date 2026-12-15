import SwiftUI

struct CallsView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @State private var number = ""
    @State private var tab = "recents"
    @State private var search = ""

    private var continuity: ContinuityCenter { model.continuity }

    private var callStatus: (text: String, color: Color) {
        if device.info.sdk > 0 && device.info.sdk < 33 {
            return ("Call audio on the Mac needs Android 13 or later", Style.orange)
        }
        return ("Ready. Calls use this Mac’s microphone and speakers.", Style.green)
    }

    var body: some View {
        VStack(spacing: 22) {
            PageHeader(title: "Calls", status: callStatus)
            HStack(alignment: .top, spacing: Style.gap) {
                dialPad
                    .frame(width: 330)
                    .frame(maxHeight: .infinity)
                    .foregroundStyle(.white)
                    .card(.night)
                VStack(spacing: Style.gap) {
                    HStack(spacing: Style.gap) {
                        CallSetupCard(device: device)
                        talkCard.frame(width: 250)
                    }
                    .frame(height: 178)
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            PillPicker(selection: $tab, options: [("recents", "Recents", nil), ("contacts", "Contacts", nil)])
                            Spacer(minLength: 8)
                            SearchField(text: $search, prompt: "Search Contacts", onCard: true)
                                .frame(maxWidth: 240)
                        }
                        .padding(14)
                        Group {
                            if tab == "recents" { recents } else { contactsList }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
                    .card()
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .screenMargins()
        .navigationTitle("Calls")
        .onChange(of: search) { if !search.isEmpty { tab = "contacts" } }
        .task(id: device.id) {
            if continuity.callLog.isEmpty { await continuity.refreshCallLog() }
        }
        .task(id: device.id) {
            // Keep the calling setup checklist live while this tab is open.
            while !Task.isCancelled {
                await continuity.refreshCallSetup()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .sheet(isPresented: Binding(
            get: { continuity.bluetoothSetup.isPairing },
            set: { if !$0 { continuity.bluetoothSetup.cancelPairing() } }
        )) {
            PairingSheet(setup: continuity.bluetoothSetup, phoneName: device.name)
        }
    }

    // MARK: Talk time

    /// How long you've talked in the last seven days.
    private var talkCard: some View {
        let since = Date().addingTimeInterval(-7 * 86_400)
        let week = continuity.callLog.filter { $0.date > since && ($0.kind == .incoming || $0.kind == .outgoing) && $0.duration > 0 }
        let missed = continuity.callLog.filter { $0.date > since && $0.kind == .missed }.count
        return VStack(alignment: .leading, spacing: 4) {
            CardHeader(title: "Talk time", subtitle: nil)
            Text("Last 7 days").font(.system(size: 12)).opacity(0.55)
            Spacer(minLength: 0)
            BigNumber(duration: TimeInterval(week.reduce(0) { $0 + $1.duration }), size: 42)
            Text("\(week.count) \(week.count == 1 ? "call" : "calls"), \(missed) missed").font(.system(size: 12.5)).opacity(0.7).monospacedDigit()
        }
        .padding(20).padding(.leading, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card(.mint)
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
        GeometryReader { geo in
            // Five rows of round keys, as large as the window allows.
            dialPad(key: min(76, max(50, (geo.size.height - 200) / 5)))
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func dialPad(key: CGFloat) -> some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)
            VStack(spacing: 5) {
                TextField("Enter a number", text: $number)
                    .textFieldStyle(.plain)
                    .heading(number.count > 13 ? 24 : 32)
                    .multilineTextAlignment(.center)
                    .onSubmit(call)
                Text(matchedContact?.name ?? " ").font(.system(size: 13)).foregroundStyle(Style.lime)
            }
            .padding(.horizontal, 20)

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(key), spacing: 16), count: 3), spacing: 12) {
                ForEach(Self.keys, id: \.0) { digit, letters in
                    DialKey(digit: digit, letters: letters, size: key) { number.append(digit) }
                }
            }

            HStack(spacing: 16) {
                Color.clear.frame(width: key, height: key)
                Button(action: call) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: key * 0.36, weight: .semibold))
                        .foregroundStyle(Style.onLime)
                        .frame(width: key, height: key)
                        .background(Style.lime, in: Circle())
                }
                .buttonStyle(PressStyle())
                .disabled(number.isEmpty)
                .opacity(number.isEmpty ? 0.35 : 1)
                .help("Call")
                Button {
                    if !number.isEmpty { number.removeLast() }
                } label: {
                    Image(systemName: "delete.left").font(.system(size: 20)).opacity(0.6)
                        .frame(width: key, height: key)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(number.isEmpty ? 0 : 1)
                .help("Delete")
            }
            Spacer(minLength: 0)
        }
    }

    private func call() {
        guard !number.isEmpty else { return }
        continuity.call(number)
    }

    // MARK: Lists

    private var recents: some View {
        Group {
            if continuity.callLog.isEmpty {
                if continuity.isLoadingCalls {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyNote(symbol: "phone", title: "No recent calls", text: "Calls you make and receive on \(device.name) appear here.")
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(continuity.callLog) { record in
                            CallRecordRow(record: record) { continuity.call(record.number) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                .softEdges(top: 4, bottom: 20)
            }
        }
    }

    private var contactsList: some View {
        let filtered = search.isEmpty ? continuity.contacts : continuity.contacts.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.number.contains(search)
        }
        return ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(filtered) { contact in
                    PersonRow(name: contact.name, detail: contact.number, call: { continuity.call(contact.number) }) {
                        ContactAvatar(name: contact.name, size: 38)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
        }
        .softEdges(top: 4, bottom: 20)
    }
}

/// Bluetooth calling: optional, adds dialing, answering and caller ID through the hands-free link
/// (call audio itself goes over USB or Wi‑Fi). Five lights for what it needs, and the next thing
/// to do underneath; once it's connected, just the one line.
struct CallSetupCard: View {
    @Environment(AppModel.self) private var model
    let device: Device

    private struct Step: Identifiable {
        let symbol: String
        let title: String
        let done: Bool
        var id: String { title }
    }

    var body: some View {
        let continuity = model.continuity
        let setup = continuity.bluetoothSetup
        let link = continuity.handsFree
        @Bindable var handsFree = continuity.handsFree
        let steps = [
            Step(symbol: "laptopcomputer", title: "Mac", done: setup.macBluetoothOn),
            Step(symbol: "hand.raised", title: "Allowed", done: setup.permission == .allowed),
            Step(symbol: "smartphone", title: "Phone", done: setup.phoneBluetoothOn == true),
            Step(symbol: "link", title: "Paired", done: setup.paired),
            Step(symbol: "phone.connection", title: "Connected", done: link.status == .connected),
        ]

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("Bluetooth calling").heading(19)
                Spacer(minLength: 8)
                if handsFree.enabled && !continuity.standingBy { nextAction }
                Toggle("Bluetooth calling", isOn: $handsFree.enabled).toggleStyle(SwitchStyle())
                    .help("Dial, answer and see caller ID through Bluetooth")
            }
            Text(summary).font(.system(size: 12.5)).foregroundStyle(Style.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    let lit = step.done && handsFree.enabled
                    if index > 0 {
                        Capsule().fill(lit && steps[index - 1].done ? Style.black : Style.hairline)
                            .frame(height: 1.5)
                            .padding(.bottom, 22)
                    }
                    VStack(spacing: 7) {
                        Image(systemName: step.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(lit ? Style.onBlack : Style.secondary)
                            .frame(width: 38, height: 38)
                            .background(lit ? Style.black : Style.soft, in: Circle())
                        Text(step.title).font(.system(size: 11)).foregroundStyle(lit ? Style.black : Style.secondary).lineLimit(1).fixedSize()
                    }
                    .frame(width: 60)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(step.title): \(step.done ? "ready" : "not ready")")
                }
            }
            .animation(.smooth, value: steps.map(\.done))
            .opacity(handsFree.enabled ? 1 : 0.5)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    /// What's going on, or the next thing that needs doing.
    private var summary: String {
        let continuity = model.continuity
        let setup = continuity.bluetoothSetup
        let link = continuity.handsFree
        if !link.enabled { return "Optional: dial, answer and see caller ID through Bluetooth. Call audio works without it." }
        if continuity.standingBy { return "Another open copy of holo.connect is handling Bluetooth." }
        if link.status == .connected { return "Connected. Dial, answer and see who’s calling from here." }
        if case .failed(let message) = setup.pairPhase { return message }
        if !setup.macBluetoothOn { return "Turn on Bluetooth on this Mac." }
        if setup.permission == .denied { return "Allow Bluetooth for holo.connect in Privacy & Security." }
        if setup.permission != .allowed { return "Click Allow when your Mac asks about Bluetooth." }
        if setup.phoneBluetoothOn != true { return "Turn on Bluetooth on \(device.name)." }
        if !setup.paired { return "Pair \(device.name) with this Mac." }
        if case .unavailable(let message) = link.status { return message }
        return "Connecting to \(device.name)…"
    }

    @ViewBuilder
    private var nextAction: some View {
        let continuity = model.continuity
        let setup = continuity.bluetoothSetup
        let link = continuity.handsFree
        Group {
            if link.status == .connected {
                Tag(symbol: "checkmark", text: "Connected", tone: .lime)
            } else if setup.turningOnMac || setup.turningOnPhone || setup.isPairing || (setup.paired && link.status == .connecting) {
                ProgressView().controlSize(.small)
            } else if !setup.macBluetoothOn {
                Button("Turn On") { setup.turnOnMacBluetooth() }
            } else if setup.permission == .denied {
                Button("Open Settings") { BluetoothSetup.openBluetoothPrivacySettings() }
            } else if setup.permission != .allowed {
                EmptyView()
            } else if setup.phoneBluetoothOn != true {
                Button("Turn On") { Task { await continuity.turnOnPhoneBluetooth() } }
            } else if !setup.paired {
                Button("Pair") { setup.dismissFailure(); continuity.pairPhone() }
                    .disabled(continuity.phoneBluetoothAddress == nil)
            } else {
                Button("Connect") { link.reconnect() }
            }
        }
        .glassStyle()
        .controlSize(.small)
    }
}

/// Shows the pairing code so it can be checked against the phone.
struct PairingSheet: View {
    let setup: BluetoothSetup
    let phoneName: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Style.onLime)
                .frame(width: 60, height: 60)
                .background(Style.lime, in: Circle())
            switch setup.pairPhase {
            case .confirm(let code):
                Text("Pair with \(phoneName)").heading(22)
                Text(code.map(String.init).joined(separator: " "))
                    .heading(44)
                    .monospacedDigit()
                Text("Make sure \(phoneName) shows the same code, then click Pair here and tap Pair on your phone.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(width: 340)
                HStack {
                    Button("Cancel", role: .cancel) { setup.cancelPairing() }.glassStyle()
                    Button("Pair") { setup.confirmCode() }
                        .keyboardShortcut(.defaultAction)
                        .prominentStyle()
                }
            case .waitingForPhone:
                Text("Tap Pair on your phone").heading(22)
                ProgressView()
                Text("\(phoneName) is asking to pair with this Mac.").foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { setup.cancelPairing() }.glassStyle()
            default:
                Text("Connecting to \(phoneName)…").heading(22)
                ProgressView()
                Text("Keep your phone unlocked and nearby.").foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { setup.cancelPairing() }.glassStyle()
            }
        }
        .padding(28)
        .frame(width: 420)
    }
}

struct DialKey: View {
    let digit: String
    let letters: String
    var size: CGFloat = 74
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(digit).font(.system(size: size * 0.4))
                if !letters.isEmpty {
                    Text(letters).font(.system(size: 8.5, weight: .medium)).kerning(1).opacity(0.45)
                }
            }
            .frame(width: size, height: size)
            .background(.white.opacity(hovering ? 0.18 : 0.09), in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .keyboardShortcut(KeyEquivalent(Character(digit)), modifiers: [])
    }
}

struct CallRecordRow: View {
    let record: CallRecord
    let call: () -> Void

    var body: some View {
        PersonRow(name: record.title, detail: subtitle, date: record.date, alert: record.kind == .missed, call: call) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(record.kind == .missed ? .white : Style.black)
                .frame(width: 38, height: 38)
                .background(record.kind == .missed ? Style.red : Palette.soft(for: record.title), in: Circle())
        }
    }

    private var symbol: String {
        switch record.kind {
        case .incoming: "arrow.down.left"
        case .outgoing: "arrow.up.right"
        case .missed: "arrow.turn.up.left"
        case .rejected: "xmark"
        case .blocked: "nosign"
        default: "phone.fill"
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

/// A person in a list: picture, name, a line about them, and a call button that appears on hover.
struct PersonRow<Picture: View>: View {
    let name: String
    let detail: String
    var date: Date?
    var alert = false
    let call: () -> Void
    @ViewBuilder var picture: Picture
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 13) {
            picture
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13.5, weight: .medium)).lineLimit(1).monospacedDigit().privacySensitive()
                    .foregroundStyle(alert ? Style.red : Style.black)
                Text(detail).font(.system(size: 12)).foregroundStyle(Style.secondary).lineLimit(1).privacySensitive()
            }
            Spacer(minLength: 8)
            if let date {
                Text(MessageDates.short(date)).font(.system(size: 12)).foregroundStyle(Style.secondary)
            }
            CircleButton(symbol: "phone", help: "Call \(name)", size: 34, tone: hovering ? .black : .soft, action: call)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(hovering ? Style.soft : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: call)
        .animation(.easeOut(duration: 0.14), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Call", call)
    }
}
