import AppKit
import SwiftUI

/// A black capsule that drops in at the top of the window while something is happening: a call,
/// files on their way, or the result of something you just did.
struct Island: View {
    @Environment(AppModel.self) private var model
    @State private var showTransfers = false

    private enum Content: Equatable { case toast(Toast), call, transfers }

    private var content: Content? {
        if let toast = model.toast { return .toast(toast) }
        if !model.continuity.callState.isIdle { return .call }
        if model.transfers.hasActive { return .transfers }
        return nil
    }

    var body: some View {
        ZStack {
            if let content {
                Group {
                    switch content {
                    case .toast(let toast): toastView(toast)
                    case .call: callView
                    case .transfers: transfersView
                    }
                }
                .frame(height: content == .call ? 48 : 42)
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .background(Color(hex: 0x0B0D13), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1) }
                .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
                .fixedSize()
                .transition(.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(.spring(response: 0.44, dampingFraction: 0.78), value: content)
    }

    private func toastView(_ toast: Toast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: toast.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(toast.isError ? Style.orange : Style.lime)
            Text(toast.message).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 460)
                .fixedSize()
            if let url = toast.revealURL {
                Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(CapsuleStyle(tone: .lime))
                    .controlSize(.small)
                    .help("Show in Finder")
            }
        }
        .padding(.leading, 17)
        .padding(.trailing, toast.revealURL == nil ? 19 : 8)
        .help(toast.message)
    }

    private var transfersView: some View {
        let active = model.transfers.transfers.filter(\.isActive)
        let progress = model.transfers.overallProgress ?? 0
        return Button { showTransfers.toggle() } label: {
            HStack(spacing: 11) {
                ZStack {
                    Circle().stroke(.white.opacity(0.18), lineWidth: 3)
                    Circle().trim(from: 0, to: max(0.03, progress))
                        .stroke(Style.lime, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.smooth, value: progress)
                }
                .frame(width: 17, height: 17)
                Text(active.count == 1 ? active[0].title : "\(active.count) transfers")
                    .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 260)
                    .fixedSize()
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 12.5)).monospacedDigit().opacity(0.6)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 17)
            .frame(maxHeight: .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showTransfers, arrowEdge: .bottom) { TransfersPopover() }
    }

    private var callView: some View {
        let continuity = model.continuity
        return HStack(spacing: 12) {
            Image(systemName: "phone.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Style.lime)
            Group {
                switch continuity.callState {
                case .ringing(let number): Text(continuity.displayName(for: number))
                case .dialing: CallProgressText(text: "Calling \(continuity.outgoingCallName)")
                case .alerting: CallProgressText(text: "Ringing \(continuity.outgoingCallName)")
                case .active(let number):
                    HStack(spacing: 9) {
                        Text(number.isEmpty ? continuity.outgoingCallName : continuity.displayName(for: number))
                        if let since = continuity.callStartedAt {
                            TimelineView(.periodic(from: since, by: 1)) { context in
                                Text(CallPanelView.duration(context.date.timeIntervalSince(since))).monospacedDigit().opacity(0.6)
                            }
                        }
                    }
                case .idle: EmptyView()
                }
            }
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            HStack(spacing: 6) {
                CallCircleButton(symbol: "phone.down.fill", color: Style.red, help: "End Call", size: 34) { continuity.endCall() }
                if case .ringing = continuity.callState {
                    CallCircleButton(symbol: "phone.fill", color: Color(hex: 0x2FC46B), help: "Answer", size: 34) { continuity.answerCall() }
                }
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 7)
    }
}

/// The phone's details and connection choices.
struct PhonePopover: View {
    @Environment(AppModel.self) private var model
    let device: Device
    let close: () -> Void

    private var rows: [(String, String)] {
        let info = device.info
        return [
            ("Model", [info.maker, info.model].filter { !$0.isEmpty }.joined(separator: " ")),
            ("Android", info.androidVersion.isEmpty ? "" : "\(info.androidVersion) (API \(info.sdk))"),
            ("Security patch", info.securityPatch ?? ""),
            ("Display", info.screenWidth.map { "\($0) × \(info.screenHeight ?? 0)" } ?? ""),
            ("Battery temperature", info.battery?.temperature.map { String(format: "%.1f °C", $0) } ?? ""),
            ("Wi‑Fi address", info.wifiIP ?? ""),
            ("Serial number", info.hardwareSerial ?? device.id),
        ].filter { !$0.1.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeader(title: device.name,
                       subtitle: device.isUSB && device.isWireless ? "Connected over USB and Wi‑Fi" : "Connected over \(device.connectionLabel)")
            if model.devices.devices.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.devices.devices) { other in
                        Button { model.devices.selectedID = other.id; close() } label: {
                            Label(other.name, systemImage: other.id == device.id ? "checkmark.circle.fill" : "circle")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(Style.hairline).frame(height: 1) }
                    HStack {
                        Text(row.0).foregroundStyle(Style.secondary)
                        Spacer(minLength: 20)
                        Text(row.1).textSelection(.enabled).lineLimit(1)
                    }
                    .font(.system(size: 12.5))
                    .padding(.vertical, 8)
                }
            }
            HStack(spacing: 8) {
                if let adb = model.adb {
                    if device.isUSB && !device.isWireless {
                        Button("Switch to Wi‑Fi") { model.pairing.switchToWiFi(device, adb: adb); close() }
                            .disabled(device.info.wifiIP == nil)
                    } else if device.isWireless {
                        Button("Disconnect Wi‑Fi") { model.pairing.disconnectWireless(device, adb: adb); close() }
                    }
                }
                Button("Restart Connection") { model.devices.restartServer(); close() }
            }
            .buttonStyle(CapsuleStyle())
        }
        .padding(20)
        .frame(width: 350)
    }
}
