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
        model.handsFree = nil
        model.answer = { [weak self] in self?.answer() }
        model.decline = { [weak self] in self?.decline() }
        present()
        startRinging()
    }

    func showActive(name: String, since: Date, handsFree: HandsFreeLink?, end: @escaping () -> Void,
                    toggleAudio: @escaping () -> Void) {
        stopRinging()
        model.mode = .active(since: since)
        model.name = name
        model.handsFree = handsFree?.isReady == true ? handsFree : nil
        model.detail = model.handsFree == nil ? "Talk on your phone or its earbuds" : ""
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
    enum Mode: Equatable { case incoming, active(since: Date) }
    var mode: Mode = .incoming
    var name = ""
    var detail = ""
    var handsFree: HandsFreeLink?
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
                Text(model.name).font(.headline).lineLimit(1)
                switch model.mode {
                case .incoming:
                    Text(model.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                case .active(let since):
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(Self.duration(context.date.timeIntervalSince(since)))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    if let handsFree = model.handsFree {
                        Label(handsFree.audioOnMac ? "On this Mac" : "On your phone",
                              systemImage: handsFree.audioOnMac ? "laptopcomputer" : "smartphone")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
                if let handsFree = model.handsFree {
                    CallCircleButton(symbol: handsFree.micMuted ? "mic.slash.fill" : "mic.fill",
                                     color: handsFree.micMuted ? .orange : Color(white: 0.45),
                                     help: handsFree.micMuted ? "Unmute" : "Mute", size: 40) { handsFree.micMuted.toggle() }
                    CallCircleButton(symbol: handsFree.audioOnMac ? "smartphone" : "laptopcomputer", color: .blue,
                                     help: handsFree.audioOnMac ? "Move call to phone" : "Move call to this Mac", size: 40) { model.toggleAudio() }
                }
                CallCircleButton(symbol: "phone.down.fill", color: .red, help: "End Call") { model.decline() }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 400, height: 104)
        .glassBackground(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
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
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(color.gradient))
                .scaleEffect(hovering ? 1.08 : 1)
                .shadow(color: color.opacity(0.35), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { h in withAnimation(.spring(response: 0.25)) { hovering = h } }
    }
}

/// A round avatar with the person's initials, like Contacts.
struct ContactAvatar: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        let colors = Palette.colors(for: name)
        Circle()
            .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay {
                if let initials = Self.initials(name) {
                    Text(initials)
                        .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.45))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
    }

    static func initials(_ name: String) -> String? {
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true }
        guard let first = words.first?.first else { return nil }
        let second = words.count > 1 ? words.last?.first.map(String.init) ?? "" : ""
        return (String(first) + second).uppercased()
    }
}
