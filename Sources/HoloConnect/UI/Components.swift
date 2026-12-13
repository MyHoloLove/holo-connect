import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Building blocks shared by holo.connect's screens: a header card per page, titled groups of
// icon rows for setup and options, status badges, activity cards and a drop zone. Content
// surfaces are quiet system fills; controls on them use Liquid Glass (see Theme.swift).

// MARK: - Icons

/// A soft, tinted icon: the symbol in its color on a light wash of the same color.
struct TintedIcon: View {
    let symbol: String
    var tint: Color = .accentColor
    var size: CGFloat = 32
    var circle = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.15), in: circle
                ? AnyShape(Circle())
                : AnyShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)))
    }
}

/// "● Connected over USB": a status line with a colored dot.
struct StatusLine: View {
    let text: String
    var color: Color = .green

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// "✓ Ready": a short colored status.
struct StatusBadge: View {
    let text: String
    var color: Color = .green
    var symbol = "checkmark.circle.fill"

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout.weight(.semibold))
            .foregroundStyle(color)
            .labelStyle(.titleAndIcon)
    }
}

/// A soft capsule with a symbol and a few words (connection, battery, storage).
struct Chip: View {
    var symbol: String?
    let text: String
    var tint: Color?

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).foregroundStyle(tint ?? .secondary) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.quinary, in: Capsule())
    }
}

// MARK: - Page header

/// The card at the top of a screen: icon, title, a status or subtitle, and the screen's main actions.
struct PageHeader<Actions: View>: View {
    let symbol: String
    var tint: Color = .accentColor
    let title: String
    var subtitle: String?
    var status: (text: String, color: Color)?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 16) {
            TintedIcon(symbol: symbol, tint: tint, size: 54, circle: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                if let status {
                    StatusLine(text: status.text, color: status.color)
                } else if let subtitle {
                    Text(subtitle).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { actions }
                .controlSize(.large)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension PageHeader where Actions == EmptyView {
    init(symbol: String, tint: Color = .accentColor, title: String, subtitle: String? = nil,
         status: (text: String, color: Color)? = nil) {
        self.init(symbol: symbol, tint: tint, title: title, subtitle: subtitle, status: status) { EmptyView() }
    }
}

extension View {
    /// Screens with a page header don't repeat their title in the window's toolbar.
    @ViewBuilder
    func hidesToolbarTitle() -> some View {
        if #available(macOS 15.0, *) {
            self.toolbar(removing: .title)
        } else {
            self
        }
    }
}

// MARK: - Grouped rows

/// A titled group of rows, like "Mirroring Setup".
struct RowGroup<Content: View, Accessory: View>: View {
    var title: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    accessory
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 10)
                Divider().padding(.horizontal, 18)
            }
            content
        }
        .padding(.bottom, 4)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

extension RowGroup where Accessory == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

/// A row with a tinted icon, a title and description, and its control on the right.
struct IconRow<Trailing: View>: View {
    let symbol: String
    var tint: Color = .accentColor
    let title: String
    var subtitle: String?
    var divider = true
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                TintedIcon(symbol: symbol, tint: tint, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    if let subtitle {
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                trailing
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            if divider {
                Divider().padding(.leading, 64).padding(.trailing, 18)
            }
        }
    }
}

extension IconRow where Trailing == EmptyView {
    init(symbol: String, tint: Color = .accentColor, title: String, subtitle: String? = nil, divider: Bool = true) {
        self.init(symbol: symbol, tint: tint, title: title, subtitle: subtitle, divider: divider) { EmptyView() }
    }
}

/// A switch for an `IconRow`.
struct RowToggle: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch)
    }
}

// MARK: - Activity cards

/// A card that leads to a screen: icon, title, a line about what's new, a count and a chevron.
struct ActivityCard: View {
    let symbol: String
    var tint: Color = .accentColor
    let title: String
    let subtitle: String
    var count: Int = 0
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                TintedIcon(symbol: symbol, tint: tint, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(tint, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.04 : 0))
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

// MARK: - Drop zone

/// A dashed drop target for files and folders, with a button to choose them instead.
struct DropZone: View {
    let title: String
    let subtitle: String
    var buttonTitle = "Choose Files…"
    let onChoose: () -> Void
    let onDrop: ([URL]) -> Void

    @State private var targeted = false

    var body: some View {
        HStack(spacing: 16) {
            TintedIcon(symbol: "square.and.arrow.up", tint: .accentColor, size: 52)
                .symbolEffect(.bounce, value: targeted)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button(action: onChoose) {
                Label(buttonTitle, systemImage: "folder")
            }
            .glassStyle()
            .controlSize(.large)
        }
        .padding(20)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.accentColor.opacity(targeted ? 0.08 : 0))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator),
                              style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            onDrop(files)
            return true
        } isTargeted: { targeted = $0 }
        .animation(.easeOut(duration: 0.15), value: targeted)
    }
}

// MARK: - Phone thumbnail

/// A small picture of the phone's screen (its last live preview), or a lock-screen stand-in.
struct PhoneThumbnail: View {
    var image: NSImage?
    var width: CGFloat = 30

    var body: some View {
        let height = width * 2.05
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(red: 0.1, green: 0.2, blue: 0.45), Color(red: 0.05, green: 0.45, blue: 0.5),
                                        Color(red: 0.1, green: 0.6, blue: 0.45)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: width * 0.2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: width * 0.2, style: .continuous)
                .strokeBorder(Color.black.opacity(0.85), lineWidth: max(1.5, width * 0.05))
        }
    }
}

// MARK: - Flow layout

/// Lays its children out in rows, wrapping to the next row when one is full (chips, tags).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Search field

/// The system search field (NSSearchField), for searching inside a panel rather than the toolbar.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String = "Search"

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.controlSize = .regular
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // Don't take the keyboard focus when a screen opens (the window gives it to the first
        // field it finds); a click still puts the cursor here.
        field.refusesFirstResponder = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak field] in field?.refusesFirstResponder = false }
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = prompt
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}
