import SwiftUI

/// The connected phone, live: its screen in a frame that leans toward the pointer.
struct PhoneHero: View {
    let device: Device
    var screen: NSImage?
    var isAsleep: Bool
    let width: CGFloat
    let action: () -> Void

    @State private var lean = CGSize.zero
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let height = width / device.info.aspectRatio
        PhoneFrame(aspectRatio: device.info.aspectRatio) {
            ZStack {
                Color.black
                if isAsleep {
                    SleepingScreen().transition(.opacity)
                } else if let screen {
                    Image(nsImage: screen).resizable().interpolation(.high).scaledToFill().transition(.opacity)
                } else {
                    ScreenPlaceholder()
                }
                // A reflection that slides across the glass as the phone leans.
                LinearGradient(stops: [.init(color: .white.opacity(0), location: 0.3), .init(color: .white.opacity(0.14), location: 0.44),
                                       .init(color: .white.opacity(0.03), location: 0.5), .init(color: .white.opacity(0), location: 0.62)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .scaleEffect(1.8)
                    .offset(x: lean.width * -width * 0.35, y: lean.height * -width * 0.35)
            }
        }
        .frame(width: width, height: height)
        .shadow(color: Color(hex: 0x27304F).opacity(0.32), radius: 26, x: 10, y: 24)
        .rotation3DEffect(.degrees(lean.width * 13), axis: (0, 1, 0), perspective: 0.5)
        .rotation3DEffect(.degrees(lean.height * -7), axis: (1, 0, 0), perspective: 0.5)
        .scaleEffect(hovering ? 1.02 : 1)
        .contentShape(RoundedRectangle(cornerRadius: width * 0.15, style: .continuous))
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                if !hovering { withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { hovering = true } }
                guard !reduceMotion else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    lean = CGSize(width: max(-1, min(1, (point.x / width - 0.5) * 2)), height: max(-1, min(1, (point.y / height - 0.5) * 2)))
                }
            case .ended:
                withAnimation(.spring(response: 0.7, dampingFraction: 0.65)) { lean = .zero; hovering = false }
            }
        }
        .onTapGesture(perform: action)
        .help("Click to mirror your phone")
        .accessibilityElement()
        .accessibilityLabel("\(device.name)’s screen")
        .accessibilityHint("Mirrors your phone")
        .accessibilityAddTraits(.isButton)
    }
}

/// What the phone shows while its screen is off: the time, on black.
struct SleepingScreen: View {
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            TimelineView(.everyMinute) { context in
                VStack(spacing: width * 0.03) {
                    Text(context.date, format: .dateTime.weekday(.wide).day().month(.abbreviated))
                        .font(.system(size: width * 0.065))
                        .foregroundStyle(.white.opacity(0.5))
                    Text(context.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: width * 0.28, weight: .light)).tracking(-width * 0.01)
                        .foregroundStyle(.white.opacity(0.92))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.top, width * 0.42)
            }
        }
        .background(Color.black)
    }
}

/// Shown until the first live picture arrives.
struct ScreenPlaceholder: View {
    var body: some View {
        ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LinearGradient(colors: [Color(hex: 0x262C40), Color(hex: 0x101218)], startPoint: .top, endPoint: .bottom))
    }
}
