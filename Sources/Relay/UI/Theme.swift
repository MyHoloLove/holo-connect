import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Surfaces

struct CardBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.055) : Color.white)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.05), radius: 10, y: 3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
            }
    }
}

extension View {
    /// A raised content card, like the tiles in System Settings.
    func card(_ padding: CGFloat = 18, radius: CGFloat = 16) -> some View {
        self.padding(padding).modifier(CardBackground(radius: radius))
    }

    /// Liquid Glass on macOS 26+, frosted material before that.
    @ViewBuilder
    func glassBackground<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
        }
    }

    @ViewBuilder
    func prominentStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    func glassStyle() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    func relayBackground() -> some View {
        self.background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
    }
}

/// White capsule call-to-action used on colorful hero banners.
struct PillButtonStyle: ButtonStyle {
    var fill: Color = .white
    var foreground: Color = .black

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .foregroundStyle(foreground)
            .background(Capsule().fill(fill))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25), value: configuration.isPressed)
    }
}

// MARK: - Building blocks

/// A System Settings–style rounded-square icon.
struct IconBadge: View {
    let symbol: String
    var color: Color = .accentColor
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: color.opacity(0.28), radius: 3, y: 1)
    }
}

struct Pill: View {
    var symbol: String?
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(tint)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

struct RingGauge: View {
    var value: Double
    var tint: Color
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, value)))
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.smooth(duration: 0.6), value: value)
    }
}

struct CapacityBar: View {
    var fraction: Double
    var tint: Color = .blue

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: max(8, geo.size.width * min(1, fraction)))
            }
        }
        .frame(height: 8)
        .animation(.smooth, value: fraction)
    }
}

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(.caption, design: .rounded).weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

/// A label + trailing control row, as used in System Settings.
struct SettingRow<Control: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            control
        }
    }
}

struct ToggleRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

// MARK: - Phone

/// A stylized Android phone with a hole-punch camera.
struct PhoneFrame<Content: View>: View {
    var aspectRatio: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let bezel = max(5, width * 0.032)
            let radius = width * 0.15
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.07)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.04), .white.opacity(0.18)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                content
                    .frame(width: width - bezel * 2, height: height - bezel * 2)
                    .clipShape(RoundedRectangle(cornerRadius: radius - bezel, style: .continuous))
                Circle()
                    .fill(Color.black)
                    .overlay(Circle().stroke(Color(white: 0.22), lineWidth: 1))
                    .frame(width: width * 0.042, height: width * 0.042)
                    .position(x: width / 2, y: bezel + width * 0.055)
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .shadow(color: .black.opacity(0.3), radius: 22, y: 12)
    }
}

// MARK: - File icons

@MainActor
enum FileIcons {
    private static var cache: [String: NSImage] = [:]

    /// Real Finder icons for each file type.
    static func icon(for file: RemoteFile) -> NSImage {
        let key = file.isDirectory ? "/folder" : file.ext
        if let cached = cache[key] { return cached }
        let type: UTType = file.isDirectory ? .folder : (UTType(filenameExtension: file.ext) ?? .data)
        let image = NSWorkspace.shared.icon(for: type)
        cache[key] = image
        return image
    }

    static var folder: NSImage { NSWorkspace.shared.icon(for: .folder) }
}

struct FileIconView: View {
    let file: RemoteFile
    var body: some View {
        Image(nsImage: FileIcons.icon(for: file))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if file.category == .apk {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Circle().fill(Color.green))
                }
            }
    }
}

// MARK: - App icons

enum Palette {
    static let pairs: [[Color]] = [
        [Color(red: 0.36, green: 0.55, blue: 1.0), Color(red: 0.2, green: 0.3, blue: 0.9)],
        [Color(red: 0.3, green: 0.85, blue: 0.55), Color(red: 0.05, green: 0.6, blue: 0.45)],
        [Color(red: 1.0, green: 0.62, blue: 0.3), Color(red: 0.95, green: 0.35, blue: 0.25)],
        [Color(red: 0.95, green: 0.4, blue: 0.6), Color(red: 0.75, green: 0.2, blue: 0.55)],
        [Color(red: 0.65, green: 0.45, blue: 1.0), Color(red: 0.42, green: 0.25, blue: 0.85)],
        [Color(red: 0.3, green: 0.8, blue: 0.95), Color(red: 0.1, green: 0.5, blue: 0.85)],
        [Color(red: 1.0, green: 0.8, blue: 0.3), Color(red: 0.97, green: 0.55, blue: 0.1)],
        [Color(red: 0.45, green: 0.5, blue: 0.6), Color(red: 0.25, green: 0.28, blue: 0.36)],
        [Color(red: 0.2, green: 0.78, blue: 0.75), Color(red: 0.05, green: 0.5, blue: 0.6)],
    ]

    static func colors(for seed: String) -> [Color] {
        var hash: UInt64 = 5381
        for byte in seed.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return pairs[Int(hash % UInt64(pairs.count))]
    }
}

struct AppIconView: View {
    let app: AndroidApp
    var size: CGFloat = 64
    var icon: AppIcon?

    var body: some View {
        if let image = icon?.image {
            if icon?.fullBleed == true {
                // Adaptive icons get the Mac's continuous-corner icon shape.
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.18), radius: size * 0.06, y: size * 0.03)
            } else {
                // Classic icons already have their own shape and transparency.
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .shadow(color: .black.opacity(0.15), radius: size * 0.05, y: size * 0.025)
            }
        } else {
            monogram
        }
    }

    private var monogram: some View {
        let colors = Palette.colors(for: app.package)
        return RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                Text(String(app.name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
            }
            .shadow(color: (colors.last ?? .black).opacity(0.3), radius: size * 0.08, y: size * 0.04)
    }
}

// MARK: - QR code

enum QRCode {
    static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}

struct QRCodeView: View {
    let text: String
    var body: some View {
        if let image = QRCode.image(for: text) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Color.clear
        }
    }
}
