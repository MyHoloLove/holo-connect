import SwiftUI

/// holo.connect's navigation: a column of round buttons at the left edge. The open screen's
/// button is ink; names appear beside the buttons as you point at them.
struct Rail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.light.rawValue

    static let width: CGFloat = 42

    var body: some View {
        VStack(spacing: 7) {
            item("Overview", "square.grid.2x2", .overview)
            item("Mirroring", "rectangle.on.rectangle", .mirroring)
            item("Apps", "square.grid.3x3", .apps)
            item("Photos", "photo.on.rectangle", .photos)
            item("Files", "folder", .location(.internalStorage))
            item("Messages", "bubble.left", .messages, dot: model.continuity.recentUnreadCount > 0)
            item("Calls", "phone", .calls)
            item("Notifications", "bell", .notifications, dot: !model.continuity.notifications.isEmpty)
            item("Wireless", "wifi", .wireless)
            Spacer(minLength: 12)
            RailButton(title: scheme == .dark ? "Light mode" : "Dark mode", symbol: scheme == .dark ? "sun.max" : "moon", selected: false, dot: false) {
                let next: AppAppearance = scheme == .dark ? .light : .dark
                appearance = next.rawValue
                next.apply()
            }
            RailButton(title: "Settings", symbol: "gearshape", selected: false, dot: false) { openSettings() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    private func item(_ title: String, _ symbol: String, _ destination: SidebarItem, dot: Bool = false) -> some View {
        RailButton(title: title, symbol: symbol, selected: isSelected(destination), dot: dot) {
            // Files reopens the folder you were in.
            if case .location = destination, case .location = model.sidebar { return }
            model.select(destination)
        }
    }

    private func isSelected(_ destination: SidebarItem) -> Bool {
        if case .location = destination, case .location = model.sidebar { return true }
        return (model.sidebar ?? .overview) == destination
    }
}

private struct RailButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let dot: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(selected ? Style.onBlack : Style.black)
                .frame(width: Rail.width, height: Rail.width)
                .background(selected ? Style.black : Style.pill, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if dot && !selected {
                        Circle().fill(Style.red).frame(width: 8, height: 8)
                            .overlay { Circle().strokeBorder(Style.canvas, lineWidth: 1.5).padding(-1.5) }
                            .offset(x: -3, y: 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .leading) {
            if hovering {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Style.onBlack)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Style.black, in: Capsule())
                    .fixedSize()
                    .offset(x: Rail.width + 8)
                    .transition(.opacity.combined(with: .offset(x: -5)))
                    .allowsHitTesting(false)
            }
        }
        .zIndex(hovering ? 1 : 0)
        .onHover { inside in withAnimation(.easeOut(duration: 0.13)) { hovering = inside } }
        .animation(.easeOut(duration: 0.18), value: selected)
        .accessibilityLabel(dot ? "\(title), new items" : title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Light, dark, or whatever the Mac is set to.
enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark, auto
    static let key = "appearance"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .auto: "Match Mac"
        }
    }

    static var current: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .light
    }

    @MainActor func apply() {
        switch self {
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .auto: NSApp.appearance = nil
        }
    }
}
