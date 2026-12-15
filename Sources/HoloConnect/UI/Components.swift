import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Building blocks shared by holo.connect's screens: the title row, cards of rows, empty states and
// the search field.

/// "● Connected over USB": a status line with a colored dot.
struct StatusLine: View {
    let text: String
    var color: Color = Style.green

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 13)).foregroundStyle(Style.secondary).lineLimit(1)
        }
    }
}

// MARK: - Page header

/// The top of a screen: its name on the same line as the window's buttons, a line about it, and
/// its actions.
struct PageHeader<Actions: View>: View {
    let title: String
    var subtitle: String?
    var status: (text: String, color: Color)?
    /// A control right after the title.
    var beside: AnyView?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title)
                        .heading(21, .semibold)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    beside
                }
                .frame(height: 25)
                if let status {
                    StatusLine(text: status.text, color: status.color)
                } else if let subtitle {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Style.secondary).lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { actions }
                .controlSize(.large)
                .fixedSize()
        }
        // Lines up with the titles inside the cards below, clear of the window's buttons.
        .padding(.leading, 22)
        .frame(height: PageHeaderMetrics.height)
    }
}

enum PageHeaderMetrics {
    /// Puts the title's middle level with the window's buttons.
    static let top: CGFloat = 12
    static let height: CGFloat = 46
    /// From the header to the cards, on most screens.
    static let gap: CGFloat = 22
}

extension PageHeader where Actions == EmptyView {
    init(title: String, subtitle: String? = nil, status: (text: String, color: Color)? = nil) {
        self.init(title: title, subtitle: subtitle, status: status) { EmptyView() }
    }
}

// MARK: - Grouped rows

/// A card of rows with a title.
struct RowGroup<Content: View, Accessory: View>: View {
    var title: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title).heading(19)
                    Spacer()
                    accessory
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 8)
            }
            content
        }
        .padding(.bottom, 8)
        .card()
    }
}

extension RowGroup where Accessory == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

/// A row with a symbol in a circle, a title and description, and its control on the right.
struct IconRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var subtitle: String?
    var divider = true
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 38, height: 38)
                    .background(Style.soft, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13.5, weight: .medium))
                    if let subtitle {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(Style.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                trailing
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            if divider { Rectangle().fill(Style.hairline).frame(height: 1).padding(.leading, 74).padding(.trailing, 22) }
        }
    }
}

extension IconRow where Trailing == EmptyView {
    init(symbol: String, title: String, subtitle: String? = nil, divider: Bool = true) {
        self.init(symbol: symbol, title: title, subtitle: subtitle, divider: divider) { EmptyView() }
    }
}

// MARK: - Loading

/// Soft shapes where content is about to be, breathing while it loads.
struct SkeletonGrid: View {
    let minimum: CGFloat
    var spacing: CGFloat = 8
    var radius: CGFloat = 16
    /// Draws a name under each shape.
    var named = false
    var fill = Style.soft
    @State private var bright = false

    var body: some View {
        GeometryReader { geo in
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: spacing)], spacing: spacing) {
                ForEach(0..<96, id: \.self) { _ in
                    if named {
                        VStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill).frame(width: 68, height: 68)
                            Capsule().fill(fill).frame(width: 54, height: 9)
                        }
                        .padding(.vertical, 14)
                    } else {
                        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill).aspectRatio(1, contentMode: .fit)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipped()
        }
        .opacity(bright ? 1 : 0.45)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { bright = true } }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

// MARK: - Empty states

/// A quiet invitation for an empty area.
struct EmptyNote: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .frame(width: 64, height: 64)
                .background(Style.soft, in: Circle())
                .padding(.bottom, 10)
            Text(title).heading(20)
            Text(text).font(.system(size: 13)).foregroundStyle(Style.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 320)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Search

/// A search field in a capsule.
struct SearchField: View {
    @Binding var text: String
    var prompt: String = "Search"
    /// On a card rather than on the canvas.
    var onCard = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(Style.secondary)
            QuietTextField(text: $text, prompt: prompt)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Style.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 11)
        .frame(height: 40)
        .background(onCard ? Style.soft : Style.pill, in: Capsule())
    }
}

/// A bare text field that doesn't take the keyboard when its screen opens (the window gives the
/// focus to the first field it finds). A click still puts the cursor in it.
private struct QuietTextField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.placeholderString = prompt
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(prompt)
        field.refusesFirstResponder = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak field] in field?.refusesFirstResponder = false }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = prompt
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        /// Esc clears the search.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)), !text.wrappedValue.isEmpty else { return false }
            text.wrappedValue = ""
            return true
        }
    }
}
