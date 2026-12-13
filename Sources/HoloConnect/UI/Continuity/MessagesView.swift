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
        HStack(spacing: 0) {
            conversationList
                .frame(width: 310)
            Divider()
            Group {
                if let conversation = continuity.conversations.first(where: { $0.id == selectedID }) {
                    ThreadView(conversation: conversation)
                        .id(conversation.id)
                } else if composingNew {
                    NewMessageView { composingNew = false }
                } else {
                    ContentUnavailableView("No Conversation Selected", systemImage: "message",
                                           description: Text("Choose a conversation, or start a new message."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Messages")
        .navigationSubtitle(device.name)
        .searchable(text: $search, placement: .toolbar, prompt: "Search Messages")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await continuity.refreshMessages() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                Button { selectedID = nil; composingNew = true } label: {
                    Label("New Message", systemImage: "square.and.pencil")
                }
                .help("New Message")
            }
        }
        .task(id: device.id) {
            if continuity.conversations.isEmpty { await continuity.refreshMessages() }
        }
    }

    private var conversationList: some View {
        VStack(spacing: 0) {
            if continuity.conversations.isEmpty {
                if continuity.isLoadingMessages {
                    ProgressView("Loading Messages…").frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    ContentUnavailableView("No Messages", systemImage: "message",
                                           description: Text("Text messages on your phone appear here."))
                }
            } else if conversations.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                List(conversations, selection: $selectedID) { conversation in
                    ConversationRow(conversation: conversation)
                        .tag(conversation.id)
                }
                .listStyle(.sidebar)
                .onChange(of: selectedID) { if selectedID != nil { composingNew = false } }
            }
        }
    }
}

struct ConversationRow: View {
    let conversation: Conversation

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ContactAvatar(name: conversation.name ?? "", size: 38)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(conversation.title).font(.headline).lineLimit(1)
                    Spacer(minLength: 4)
                    if let date = conversation.last?.date {
                        Text(MessageDates.short(date)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(conversation.last?.body ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if conversation.unreadCount > 0 {
                Circle().fill(Color.accentColor).frame(width: 9, height: 9).padding(.top, 6)
            }
        }
        .padding(.vertical, 4)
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
                ContactAvatar(name: conversation.name ?? "", size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(conversation.title).font(.headline)
                    if conversation.name != nil {
                        Text(conversation.address).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { model.continuity.call(conversation.address) } label: {
                    Image(systemName: "phone.fill")
                }
                .glassStyle()
                .help("Call \(conversation.title)")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            Divider()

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
        GlassGroup(spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Text Message", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .glassBackground(in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    .onSubmit(send)
                SendButton(isSending: isSending,
                           disabled: draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending,
                           action: send)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Send (⌘↩)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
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
            Text(message.body)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(message.isIncoming ? Color.primary : Color.white)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(message.isIncoming ? AnyShapeStyle(Color.primary.opacity(0.09)) : AnyShapeStyle(Color.accentColor))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("To:").foregroundStyle(.secondary)
                TextField("Name or number", text: $recipient).textFieldStyle(.plain)
            }
            .padding(14)
            Divider()
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions) { contact in
                        Button { recipient = contact.number } label: {
                            HStack {
                                ContactAvatar(name: contact.name, size: 26)
                                Text(contact.name)
                                Spacer()
                                Text(contact.number).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Divider()
            }
            Spacer()
            GlassGroup(spacing: 8) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Text Message", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...6)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .glassBackground(in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                    SendButton(isSending: isSending,
                               disabled: recipient.isEmpty || draft.trimmingCharacters(in: .whitespaces).isEmpty || isSending,
                               action: send)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .alert("Couldn’t Send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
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

/// The round send button: prominent glass in the accent color, like Messages.
struct SendButton: View {
    let isSending: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isSending ? "ellipsis" : "arrow.up")
                .font(.system(size: 14, weight: .bold))
                .frame(width: 22, height: 22)
        }
        .glassCircleStyle(tint: .accentColor)
        .disabled(disabled)
    }
}
