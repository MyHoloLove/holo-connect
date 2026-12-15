import SwiftUI

struct MessagesView: View {
    @Environment(AppModel.self) private var model
    let device: Device

    @State private var selectedID: Int?
    @State private var search = ""
    @State private var composingNew = false

    private var continuity: ContinuityCenter { model.continuity }

    private var conversations: [Conversation] {
        guard !search.isEmpty else { return continuity.conversations }
        return continuity.conversations.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.address.contains(search)
                || ($0.last?.body.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 22) {
            PageHeader(title: "Messages", subtitle: "Text messages on \(device.name)") {
                CircleButton(symbol: "arrow.clockwise", help: "Refresh") { Task { await continuity.refreshMessages() } }
                    .disabled(continuity.isLoadingMessages)
                Button { withAnimation(.move) { selectedID = nil; composingNew = true } } label: {
                    Label("New Message", systemImage: "plus")
                }
                .prominentStyle()
            }
            HStack(spacing: Style.gap) {
                conversationList
                    .frame(width: 330)
                    .card()
                Group {
                    if let conversation = continuity.conversations.first(where: { $0.id == selectedID }) {
                        ThreadView(conversation: conversation)
                            .id(conversation.id)
                    } else if composingNew {
                        NewMessageView { composingNew = false }
                    } else {
                        EmptyNote(symbol: "bubble.left.and.bubble.right", title: "Pick a conversation",
                                  text: "Or start a new message. It’s sent from your phone.")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
                .card()
                .transition(.opacity)
            }
        }
        .screenMargins()
        .navigationTitle("Messages")
        .task(id: device.id) {
            if continuity.conversations.isEmpty { await continuity.refreshMessages() }
        }
    }

    private var conversationList: some View {
        VStack(spacing: 0) {
            SearchField(text: $search, prompt: "Search", onCard: true)
                .padding(14)
            if continuity.conversations.isEmpty {
                Group {
                    if continuity.isLoadingMessages {
                        ProgressView("Loading Messages…")
                    } else if let error = continuity.messageError {
                        ContentUnavailableView {
                            Label("Couldn’t Load Messages", systemImage: "exclamationmark.bubble")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("Try Again") { Task { await continuity.refreshMessages() } }
                                .glassStyle()
                        }
                    } else {
                        EmptyNote(symbol: "message", title: "No messages", text: "Text messages on your phone appear here.")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if conversations.isEmpty {
                ContentUnavailableView.search(text: search)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(conversations) { conversation in
                                ConversationRow(conversation: conversation, selected: conversation.id == selectedID) { select(conversation.id) }
                                    .id(conversation.id)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                    }
                    .softEdges(top: 4, bottom: 20)
                    .focusable()
                    .focusEffectDisabled()
                    .onMoveCommand { direction in
                        guard direction == .up || direction == .down else { return }
                        let ids = conversations.map(\.id)
                        let current = selectedID.flatMap(ids.firstIndex) ?? (direction == .down ? -1 : ids.count)
                        let next = min(ids.count - 1, max(0, current + (direction == .down ? 1 : -1)))
                        select(ids[next])
                        proxy.scrollTo(ids[next])
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func select(_ id: Int) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            selectedID = id
            composingNew = false
        }
    }
}

struct ConversationRow: View {
    let conversation: Conversation
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                ContactAvatar(name: conversation.title, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(conversation.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1).privacySensitive()
                        Spacer(minLength: 4)
                        if let date = conversation.last?.date {
                            Text(MessageDates.short(date)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Text(conversation.last?.body ?? "").privacySensitive()
                            .font(.system(size: 12.5))
                            .foregroundStyle(Style.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if conversation.unreadCount > 0 { Tag(text: conversation.unreadCount > 99 ? "99+" : "\(conversation.unreadCount)", tone: .lime) }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(selected ? Style.soft : (hovering ? Style.soft.opacity(0.55) : .clear))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ThreadView: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    @State private var draft = ""
    @State private var isSending = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ContactAvatar(name: conversation.title, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(conversation.title).heading(18).privacySensitive()
                    if conversation.name != nil {
                        Text(conversation.address).font(.caption).foregroundStyle(.secondary).privacySensitive()
                    }
                }
                Spacer()
                // Business senders ("AD-STORE") have no number to call.
                if conversation.address.filter(\.isNumber).count >= 5, !conversation.address.contains(where: \.isLetter) {
                    CircleButton(symbol: "phone", help: "Call \(conversation.title)", tone: .soft) { model.continuity.call(conversation.address) }
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 14)
            .frame(height: 68)
            .overlay(alignment: .bottom) { Rectangle().fill(Style.hairline).frame(height: 1) }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(conversation.messages.enumerated()), id: \.element.id) { index, message in
                            if index == 0 || !Calendar.current.isDate(message.date, inSameDayAs: conversation.messages[index - 1].date) {
                                Text(MessageDates.separator(message.date))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 12)
                                    .padding(.bottom, 4)
                            }
                            MessageBubble(message: message)
                                .id(message.id)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
                .onAppear { proxy.scrollTo(conversation.messages.last?.id, anchor: .bottom) }
                .onChange(of: conversation.messages.count) {
                    withAnimation { proxy.scrollTo(conversation.messages.last?.id, anchor: .bottom) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            }
        }
        .alert("Couldn’t Send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Text Message", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...6)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Style.soft, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                .onSubmit(send)
            SendButton(isSending: isSending,
                       disabled: draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending,
                       action: send)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Send (⌘↩)")
        }
        .padding(14)
        .background(Style.card)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        isSending = true
        Task {
            do {
                try await model.continuity.send(text, to: conversation.address)
                draft = ""
            } catch {
                self.error = error.localizedDescription
            }
            isSending = false
        }
    }
}

struct MessageBubble: View {
    let message: SMSMessage

    var body: some View {
        HStack {
            if !message.isIncoming { Spacer(minLength: 60) }
            Text(message.body).privacySensitive()
                .textSelection(.enabled)
                .font(.system(size: 13))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .foregroundStyle(message.isIncoming ? Style.black : Style.onBlack)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(message.isIncoming ? Style.soft : Style.black)
                )
                .help(message.date.formatted(date: .abbreviated, time: .shortened))
            if message.isIncoming { Spacer(minLength: 60) }
        }
    }
}

struct NewMessageView: View {
    @Environment(AppModel.self) private var model
    let onDone: () -> Void

    @State private var recipient = ""
    @State private var draft = ""
    @State private var isSending = false
    @State private var error: String?

    private var suggestions: [PhoneContact] {
        guard recipient.count >= 2 else { return [] }
        return Array(model.continuity.contacts.filter {
            $0.name.localizedCaseInsensitiveContains(recipient) || $0.number.contains(recipient)
        }.prefix(6))
    }

    private var canSend: Bool {
        !recipient.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button("Cancel", action: onDone)
                        .glassStyle()
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    VStack(spacing: 1) {
                        Text("New Message").heading(18)
                        Text("Sent from your phone").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(action: send) {
                        if isSending { ProgressView().controlSize(.small) } else { Text("Send") }
                    }
                    .prominentStyle()
                    .disabled(!canSend)
                    .keyboardShortcut(.return, modifiers: .command)
                }

                section("To") {
                    HStack(spacing: 10) {
                        Image(systemName: "person").foregroundStyle(Style.secondary)
                        TextField("Name or phone number", text: $recipient).textFieldStyle(.plain)
                    }
                    if !suggestions.isEmpty {
                        Divider().padding(.vertical, 6)
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(suggestions) { contact in
                                Button { recipient = contact.number } label: {
                                    HStack {
                                        ContactAvatar(name: contact.name, size: 26)
                                        Text(contact.name)
                                        Spacer()
                                        Text(contact.number).foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                section("Message") {
                    TextField("Text Message", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .lineLimit(4...12)
                }
            }
            .padding(22)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .alert("Couldn’t Send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).caption()
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Style.soft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func send() {
        isSending = true
        Task {
            do {
                try await model.continuity.send(draft, to: recipient)
                onDone()
            } catch {
                self.error = error.localizedDescription
            }
            isSending = false
        }
    }
}

enum MessageDates {
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }

    static func separator(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today " + date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday " + date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
    }
}

/// The round send button: lime once there's something to send.
struct SendButton: View {
    let isSending: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isSending ? "ellipsis" : "arrow.up")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(disabled ? Style.secondary : Style.onLime)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 42, height: 42)
                .background(disabled ? Style.soft : Style.lime, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .disabled(disabled)
        .animation(.easeOut(duration: 0.2), value: disabled)
    }
}
