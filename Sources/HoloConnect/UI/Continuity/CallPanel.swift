import AppKit
import Observation
import SwiftUI

/// The floating incoming/active call card, styled like FaceTime's call alert.
@MainActor
final class CallPanelController {
    var answer: () -> Void = {}
    var decline: () -> Void = {}

    private var panel: NSPanel?
    private let model = CallPanelModel()
    private var ringTimer: Timer?

    func showIncoming(name: String, detail: String) {
        model.mode = .incoming
        model.name = name
        model.detail = detail
        model.audio = nil
        model.answer = { [weak self] in self?.answer() }
        model.decline = { [weak self] in self?.decline() }
        present()
        startRinging()
    }

    func showActive(name: String, since: Date, audio: CallAudioRoute, end: @escaping () -> Void,
                    toggleAudio: @escaping () -> Void) {
        stopRinging()
        model.mode = .active(since: since)
        model.name = name
        model.audio = audio
        model.detail = ""
        model.decline = end
        model.toggleAudio = toggleAudio
        present()
    }

    func showOutgoing(name: String, status: CallPanelModel.Outgoing, audio: CallAudioRoute,
                      end: @escaping () -> Void, toggleAudio: @escaping () -> Void) {
        stopRinging()
        model.mode = .outgoing(status)
        model.name = name
        model.audio = audio
        model.detail = ""
        model.decline = end
        model.toggleAudio = toggleAudio
        present()
    }

    func hide() {
        stopRinging()
        panel?.orderOut(nil)
    }

    private func present() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width - 14, y: frame.maxY - panel.frame.height - 14))
        }
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let host = NSHostingView(rootView: CallPanelView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 104)
        let panel = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private func startRinging() {
        stopRinging()
        NSSound(named: "Glass")?.play()
        ringTimer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: true) { _ in
            NSSound(named: "Glass")?.play()
        }
    }

    private func stopRinging() {
        ringTimer?.invalidate()
        ringTimer = nil
    }
}

@MainActor @Observable
final class CallPanelModel {
    enum Outgoing: Equatable {
        case calling, ringing
        var text: String { self == .calling ? "Calling" : "Ringing" }
    }

    enum Mode: Equatable { case incoming, outgoing(Outgoing), active(since: Date) }
    var mode: Mode = .incoming
    var name = ""
    var detail = ""
    var audio: CallAudioRoute?
    @ObservationIgnored var answer: () -> Void = {}
    @ObservationIgnored var toggleAudio: () -> Void = {}
    @ObservationIgnored var decline: () -> Void = {}
}

struct CallPanelView: View {
    let model: CallPanelModel

    var body: some View {
        HStack(spacing: 14) {
            ContactAvatar(name: model.name, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name).heading(17, .medium).lineLimit(1)
                switch model.mode {
                case .incoming:
                    Text(model.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                case .outgoing(let status):
                    CallProgressText(text: status.text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let audio = model.audio {
                        Label(Self.where(audio.state), systemImage: audio.isOnMac ? "laptopcomputer" : "smartphone")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .help(audio.failure ?? "")
                    }
                case .active(let since):
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(Self.duration(context.date.timeIntervalSince(since)))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    if let audio = model.audio {
                        Label(Self.where(audio.state), systemImage: audio.isOnMac ? "laptopcomputer" : "smartphone")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .help(audio.failure ?? "")
                    } else {
                        Text(model.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            if model.mode == .incoming {
                CallCircleButton(symbol: "phone.down.fill", color: .red, help: "Decline") { model.decline() }
                CallCircleButton(symbol: "phone.fill", color: .green, help: "Answer") { model.answer() }
            } else {
                if let audio = model.audio {
                    if audio.state == .live {
                        CallCircleButton(symbol: audio.micMuted ? "mic.slash.fill" : "mic.fill",
                                         color: audio.micMuted ? .orange : Color(white: 0.45),
                                         help: audio.micMuted ? "Unmute" : "Mute", size: 40) { audio.micMuted.toggle() }
                    }
                    CallCircleButton(symbol: audio.isOnMac ? "smartphone" : "laptopcomputer", color: .blue,
                                     help: audio.isOnMac ? "Move call to phone" : "Move call to this Mac", size: 40) { model.toggleAudio() }
                }
                CallCircleButton(symbol: "phone.down.fill", color: .red, help: "End Call") { model.decline() }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 400, height: 104)
        .glassBackground(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    static func `where`(_ state: CallAudioRoute.State) -> String {
        switch state {
        case .live: "On this Mac"
        case .starting: "Moving to this Mac…"
        case .failed: "On your phone (couldn’t move it)"
        case .off: "On your phone"
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct CallCircleButton: View {
    let symbol: String
    let color: Color
    let help: String
    var size: CGFloat = 44
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if #available(macOS 26.0, *) {
            // Tinted, interactive Liquid Glass: green to answer or call, red to end.
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(isEnabled ? color : nil).interactive(isEnabled), in: Circle())
            .opacity(isEnabled ? 1 : 0.45)
            .help(help)
        } else {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(Circle().fill(color))
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.45)
            .help(help)
        }
    }
}

/// A round avatar with the person's initials, like Contacts. Numbers and business senders get a
/// color of their own too.
struct ContactAvatar: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(Palette.soft(for: name))
            .frame(width: size, height: size)
            .overlay {
                if let initials = Self.initials(name) {
                    Text(initials).font(.system(size: size * 0.36, weight: .medium)).privacySensitive()
                } else {
                    Image(systemName: "person").font(.system(size: size * 0.38, weight: .medium))
                }
            }
            .foregroundStyle(Style.black)
    }

    static func initials(_ name: String) -> String? {
        var name = Substring(name)
        // Business senders: "AD-AIRTEL-S" is Airtel.
        let parts = name.split(separator: "-")
        if parts.count >= 2, parts[0].count == 2, parts[0].allSatisfy(\.isUppercase) { name = parts[1] }
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true }
        guard let first = words.first?.first else { return nil }
        let second = words.count > 1 ? words.last?.first.map(String.init) ?? "" : ""
        return (String(first) + second).uppercased()
    }
}

/// "Calling…" / "Ringing…" with dots that fill in, like the Phone app.
struct CallProgressText: View {
    let text: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.45)) { context in
            let dots = Int(context.date.timeIntervalSinceReferenceDate / 0.45) % 4
            HStack(spacing: 0) {
                Text(text)
                Text(String(repeating: ".", count: dots))
                Text(String(repeating: ".", count: 3 - dots)).hidden()
            }
            .lineLimit(1)
            .contentTransition(.identity)
        }
        .accessibilityLabel(text)
    }
}
