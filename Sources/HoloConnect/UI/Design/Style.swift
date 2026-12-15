import AppKit
import SwiftUI

// holo.connect's look: a quiet canvas with a bento of cards on it. Most cards are white; a few
// are near-black, lavender or mint. Type is light and tight, numbers are large with small units,
// main actions are black, and lime marks the one thing to look at. In dark mode the same roles
// flip. Glass is for things that float over content.

enum Style {
    // Surfaces
    static let canvas = Color(light: 0xF2F3F7, dark: 0x0C0D10)
    static let card = Color(light: 0xFFFFFF, dark: 0x17181D)
    /// Rows and wells inside a card.
    static let soft = Color(light: 0xF4F5F8, dark: 0x22242B)
    /// Pills and round buttons that sit on the canvas.
    static let pill = Color(light: 0xE7E9EF, dark: 0x1E2026)
    static let hairline = Color(light: 0xE6E8EE, dark: 0x2A2C34)
    /// The near-black card. Its content is always drawn for dark.
    static let night = Color(light: 0x0B0D13, dark: 0x1B1D24)
    static let lavender = Color(light: 0xDCE2F1, dark: 0x262C40)
    static let mint = Color(light: 0xCBE3D7, dark: 0x1C3A2E)

    // Ink
    static let black = Color(light: 0x101116, dark: 0xF3F4F7)
    static let onBlack = Color(light: 0xFFFFFF, dark: 0x101116)
    static let secondary = Color(light: 0x8A8E9A, dark: 0x8C909C)

    // Marks
    static let lime = Color(hex: 0xE4F77E)
    static let onLime = Color(hex: 0x15180A)
    static let violet = Color(hex: 0x9A78F0)
    static let gold = Color(hex: 0xF0B56A)
    static let teal = Color(hex: 0x35B7A6)
    static let orange = Color(hex: 0xFF6B2C)
    static let red = Color(hex: 0xFF4558)
    static let green = Color(light: 0x1E9E63, dark: 0x3CD08A)

    static let radius: CGFloat = 26
    static let gap: CGFloat = 12
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }

    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Animation {
    /// The app's standard movement.
    static let move = Animation.spring(response: 0.42, dampingFraction: 0.82)
}

// MARK: - Type

extension View {
    /// Titles and headings: regular weight, set tight.
    func heading(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        font(.system(size: size, weight: weight)).tracking(size * -0.028)
    }

    /// The small print under a heading or above a number.
    func caption() -> some View {
        font(.system(size: 12)).foregroundStyle(Style.secondary)
    }
}

/// "20.5 GB": a large light number with its unit set small beside it.
struct BigNumber: View {
    /// Alternating numbers and units: ["3", "h", "43", "m"].
    let parts: [String]
    var size: CGFloat = 40

    init(_ parts: String..., size: CGFloat = 40) {
        self.parts = parts
        self.size = size
    }

    init(duration seconds: TimeInterval, size: CGFloat = 40) {
        let minutes = Int(seconds / 60)
        parts = minutes >= 60 ? ["\(minutes / 60)", "h", "\(minutes % 60)", "m"] : ["\(minutes)", "m"]
        self.size = size
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index.isMultiple(of: 2) {
                    Text(part).heading(size).monospacedDigit().contentTransition(.numericText())
                        .padding(.leading, index > 0 ? size * 0.16 : 0)
                } else {
                    Text(part).font(.system(size: size * 0.42)).foregroundStyle(Style.secondary)
                        .padding(.leading, part.count > 1 ? size * 0.14 : size * 0.05)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Cards

enum CardTone {
    case white, night, lavender, mint, lime

    var fill: Color {
        switch self {
        case .white: Style.card
        case .night: Style.night
        case .lavender: Style.lavender
        case .mint: Style.mint
        case .lime: Style.lime
        }
    }
}

extension View {
    /// Puts content on a card. Near-black cards draw their content for dark; lime ones for light.
    @ViewBuilder
    func card(_ tone: CardTone = .white, radius: CGFloat = Style.radius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch tone {
        case .night: self.environment(\.colorScheme, .dark).background(tone.fill, in: shape)
        case .lime: self.environment(\.colorScheme, .light).background(tone.fill, in: shape)
        default: self.background(tone.fill, in: shape)
        }
    }
}

/// The top line of a card: its name, a line about it, and round buttons on the right.
struct CardHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).heading(19).lineLimit(1)
                if let subtitle { Text(subtitle).caption().lineLimit(1) }
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            trailing
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

// MARK: - Buttons

/// A round button with a thin symbol. Fills with ink when hovered or selected.
struct CircleButton: View {
    enum Tone { case pill, soft, black, clear }
    let symbol: String
    let help: String
    var size: CGFloat = 40
    var tone: Tone = .pill
    var selected = false
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let inked = selected || tone == .black || (hovering && isEnabled)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.36, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(inked ? Style.onBlack : Style.black)
                .frame(width: size, height: size)
                .background(inked ? Style.black : fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: inked)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fill: Color {
        switch tone {
        case .pill: Style.pill
        case .soft: Style.soft
        case .black: Style.black
        case .clear: .clear
        }
    }
}

/// Gives a little when pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// A capsule button: ink for the main action, a quiet fill otherwise.
struct CapsuleStyle: ButtonStyle {
    enum Tone { case black, quiet, lime, red, veil }
    var tone: Tone = .quiet
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let height: CGFloat = controlSize == .small || controlSize == .mini ? 28 : (controlSize == .large || controlSize == .extraLarge ? 40 : 34)
        configuration.label
            .font(.system(size: height >= 40 ? 13.5 : 12.5, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, height * 0.45)
            .frame(minHeight: height)
            .background(background, in: Capsule())
            .overlay { Capsule().fill((tone == .black ? Style.onBlack : Style.black).opacity(hovering && isEnabled ? 0.1 : 0)) }
            .opacity(isEnabled ? 1 : 0.38)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }

    private var background: Color {
        switch tone {
        case .black: Style.black
        case .quiet: Style.pill
        case .lime: Style.lime
        case .red: Style.red
        case .veil: .white.opacity(0.14) // on near-black
        }
    }

    private var foreground: Color {
        switch tone {
        case .black: Style.onBlack
        case .quiet: Style.black
        case .lime: Style.onLime
        case .red, .veil: .white
        }
    }
}

/// "Mirror Screen ↗": a white capsule ending in a black circle.
struct ArrowButton: View {
    let title: String
    var symbol = "arrow.up.right"
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Style.black)
                    .padding(.leading, 20).padding(.trailing, 14)
                Spacer(minLength: 0)
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(hovering ? Style.onLime : Style.onBlack)
                    .rotationEffect(.degrees(hovering && symbol == "arrow.up.right" ? 45 : 0))
                    .frame(width: 40, height: 40)
                    .background(hovering ? Style.lime : Style.black, in: Circle())
            }
            .padding(5)
            .background(Style.card, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { hovering = $0 && isEnabled }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
    }
}

/// A small lime or quiet label, for a fact worth noticing.
struct Tag: View {
    var symbol: String?
    let text: String
    var tone: CapsuleStyle.Tone = .quiet

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
            Text(text).monospacedDigit()
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(tone == .lime ? Style.onLime : (tone == .black ? Style.onBlack : Style.black))
        .padding(.horizontal, 9)
        .frame(height: 23)
        .background(tone == .lime ? Style.lime : (tone == .black ? Style.black : Style.soft), in: Capsule())
        .fixedSize()
    }
}

/// A switch in the app's own colors.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) { configuration.isOn.toggle() } } label: {
            Capsule().fill(configuration.isOn ? Style.black : Style.secondary.opacity(0.3))
                .frame(width: 44, height: 26)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(configuration.isOn ? Style.lime : .white).padding(3)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: - Choices

/// Capsules in a row; the chosen one is ink.
struct PillPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String, symbol: String?)]
    @Namespace private var space

    init(selection: Binding<Value>, options: [(value: Value, title: String, symbol: String?)]) {
        _selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { selection = option.value }
                } label: {
                    Group {
                        if let symbol = option.symbol {
                            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 16)
                        } else {
                            Text(option.title).font(.system(size: 12.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(selected ? Style.onBlack : Style.black)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background {
                        if selected { Capsule().fill(Style.black).matchedGeometryEffect(id: "selection", in: space) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(option.title)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Style.pill, in: Capsule())
        .fixedSize()
    }
}

/// A capsule for a place or a filter; ink when chosen.
struct PlaceChip<Icon: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { icon; Text(title) }
        }
        .buttonStyle(CapsuleStyle(tone: selected ? .black : .quiet))
        .controlSize(.large)
        .fixedSize()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension PlaceChip where Icon == Image {
    init(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) {
        self.init(title: title, selected: selected, action: action) { Image(systemName: symbol) }
    }
}

/// An option you turn on and off: its circle fills with ink when on.
struct ToggleRow: View {
    let title: String
    let symbol: String
    var detail: String?
    @Binding var isOn: Bool
    @State private var hovering = false

    var body: some View {
        Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { isOn.toggle() } } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isOn ? Style.onBlack : Style.secondary)
                    .frame(width: 38, height: 38)
                    .background(isOn ? Style.black : Style.card, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(detail ?? (isOn ? "On" : "Off")).font(.system(size: 11.5)).foregroundStyle(Style.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Circle().fill(isOn ? Style.green : Style.secondary.opacity(0.35)).frame(width: 6, height: 6)
                    .padding(.trailing, 6)
            }
            .padding(9)
            .background(Style.soft, in: Capsule())
            .overlay { Capsule().strokeBorder(Style.black.opacity(hovering ? 0.16 : 0), lineWidth: 1) }
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

// MARK: - Dropping files

/// Feedback while files are dragged over a screen.
struct DropCurtain: View {
    let symbol: String
    let title: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Style.radius, style: .continuous).fill(Style.canvas.opacity(0.82))
            RoundedRectangle(cornerRadius: Style.radius, style: .continuous)
                .strokeBorder(Style.black, style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
            VStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(Style.onLime)
                    .frame(width: 60, height: 60).background(Style.lime, in: Circle())
                Text(title).heading(22)
            }
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

extension View {
    /// Lets scrolling content fade out at the edges instead of being cut off.
    func softEdges(top: CGFloat = 12, bottom: CGFloat = 22) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
            }
        }
    }
}
