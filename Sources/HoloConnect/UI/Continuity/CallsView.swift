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
            if !continuity.callState.isIdle { activeCallBanner }
            HStack(spacing: 0) {
                dialPad
                    .frame(width: 330)
                    .frame(maxHeight: .infinity)
                Divider()
                VStack(spacing: 0) {
                    CallSetupCard(device: device)
                        .padding([.horizontal, .top], 12)
                    Picker("", selection: $tab) {
                        Text("Recents").tag("recents")
                        Text("Contacts").tag("contacts")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                    .padding(12)
                    Group {
                        if tab == "recents" { recents } else { contactsList }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .navigationTitle("Calls")
        .navigationSubtitle(device.name)
        .searchable(text: $search, placement: .toolbar, prompt: "Search Contacts")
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
            case .dialing:
                CallProgressText(text: "Calling \(continuity.outgoingCallName)").font(.headline)
                Spacer()
                CallCircleButton(symbol: "phone.down.fill", color: .red, help: "End Call", size: 32) { continuity.endCall() }
            case .alerting:
                CallProgressText(text: "Ringing \(continuity.outgoingCallName)").font(.headline)
                Spacer()
                CallCircleButton(symbol: "phone.down.fill", color: .red, help: "End Call", size: 32) { continuity.endCall() }
            case .active(let number):
                Text(number.isEmpty ? "On a call with \(continuity.outgoingCallName)" : "On a call with \(continuity.displayName(for: number))").font(.headline)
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
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassBackground(in: Capsule(), tint: Color.green.opacity(0.22))
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 2)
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

            GlassGroup(spacing: 14) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(74), spacing: 18), count: 3), spacing: 14) {
                    ForEach(Self.keys, id: \.0) { key, letters in
                        DialKey(digit: key, letters: letters) { number.append(key) }
                    }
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
                if continuity.isLoadingCalls {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("No Recent Calls", systemImage: "phone",
                                           description: Text("Calls you make and receive on \(device.name) appear here."))
                }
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

/// "Talk on calls from this Mac": a live checklist that sets up Bluetooth, pairing and the
/// hands-free connection from inside holo.connect. Collapses to a slim bar once everything is ready.
struct CallSetupCard: View {
    @Environment(AppModel.self) private var model
    let device: Device

    var body: some View {
        let continuity = model.continuity
        let setup = continuity.bluetoothSetup
        let link = continuity.handsFree
        @Bindable var handsFree = continuity.handsFree

        if link.status == .connected {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Calls use this Mac’s microphone and speakers").font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                Toggle("", isOn: $handsFree.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .help("Talk on calls from this Mac")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .modifier(CardBackground(radius: 12))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Talk on calls from this Mac").font(.headline)
                    Spacer()
                    Toggle("", isOn: $handsFree.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                if handsFree.enabled {
                    SetupStepRow(title: "Bluetooth on this Mac", done: setup.macBluetoothOn, busy: setup.turningOnMac) {
                        Button("Turn On") { setup.turnOnMacBluetooth() }
                    }
                    SetupStepRow(title: "holo.connect can use Bluetooth", done: setup.permission == .allowed, busy: false,
                                 note: setup.permission == .denied ? "Turned off in Privacy & Security" : nil) {
                        if setup.permission == .denied {
                            Button("Open Settings") { BluetoothSetup.openBluetoothPrivacySettings() }
                        } else {
                            Text("Click Allow when asked").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    SetupStepRow(title: "Bluetooth on \(device.name)", done: setup.phoneBluetoothOn == true, busy: setup.turningOnPhone) {
                        Button("Turn On") { Task { await continuity.turnOnPhoneBluetooth() } }
                    }
                    SetupStepRow(title: "Paired with this Mac", done: setup.paired, busy: setup.isPairing,
                                 note: failure(setup.pairPhase)) {
                        Button("Pair") { setup.dismissFailure(); continuity.pairPhone() }
                            .disabled(!setup.macBluetoothOn || setup.phoneBluetoothOn != true || continuity.phoneBluetoothAddress == nil)
                    }
                    SetupStepRow(title: "Connected for calls", done: false, busy: link.status == .connecting,
                                 note: connectionNote(link.status)) {
                        Button("Connect") { link.reconnect() }
                            .disabled(!setup.paired || !setup.macBluetoothOn)
                    }
                } else {
                    Text("Turn on to answer and make calls with this Mac’s microphone and speakers.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(14)
            .modifier(CardBackground(radius: 14))
        }
    }

    private func failure(_ phase: BluetoothSetup.PairPhase) -> String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    private func connectionNote(_ status: HandsFreeLink.Status) -> String? {
        if case .unavailable(let message) = status { return message }
        return nil
    }
}

private struct SetupStepRow<Action: View>: View {
    let title: String
    let done: Bool
    let busy: Bool
    var note: String?
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if done {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout).foregroundStyle(done ? Color.secondary : Color.primary).lineLimit(1)
                if let note {
                    Text(note).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if !done && !busy { action.controlSize(.small).glassStyle() }
        }
    }
}

/// Shows the pairing code so it can be checked against the phone.
struct PairingSheet: View {
    let setup: BluetoothSetup
    let phoneName: String

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 34))
                .foregroundStyle(.tint)
            switch setup.pairPhase {
            case .confirm(let code):
                Text("Pair with \(phoneName)").font(.title2.weight(.semibold))
                Text(code.map(String.init).joined(separator: " "))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("Make sure \(phoneName) shows the same code, then click Pair here and tap Pair on your phone.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(width: 340)
                HStack {
                    Button("Cancel", role: .cancel) { setup.cancelPairing() }
                    Button("Pair") { setup.confirmCode() }
                        .keyboardShortcut(.defaultAction)
                        .prominentStyle()
                }
            case .waitingForPhone:
                Text("Tap Pair on your phone").font(.title2.weight(.semibold))
                ProgressView()
                Text("\(phoneName) is asking to pair with this Mac.").foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { setup.cancelPairing() }
            default:
                Text("Connecting to \(phoneName)…").font(.title2.weight(.semibold))
                ProgressView()
                Text("Keep your phone unlocked and nearby.").foregroundStyle(.secondary)
                Button("Cancel", role: .cancel) { setup.cancelPairing() }
            }
        }
        .padding(28)
        .frame(width: 420)
    }
}

struct DialKey: View {
    let digit: String
    let letters: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(digit).font(.system(size: 28, weight: .regular, design: .rounded))
                Text(letters.isEmpty ? " " : letters).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(width: 64, height: 64)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Circle(), interactive: true)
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
