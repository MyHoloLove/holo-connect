import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Surfaces and buttons (see Design/Style.swift for the colors and cards)

extension View {
    /// Liquid Glass on macOS 26+, frosted material before that. For surfaces floating over content.
    @ViewBuilder
    func glassBackground<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .background(tint.map { AnyShapeStyle($0.opacity(0.25)) } ?? AnyShapeStyle(Color.clear), in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
        }
    }

    /// The main action on a screen: ink, or red to stop something.
    func prominentStyle(tint: Color? = nil) -> some View { buttonStyle(CapsuleStyle(tone: tint == nil ? .black : .red)) }

    /// Any other button.
    func glassStyle() -> some View { buttonStyle(CapsuleStyle()) }

    /// A text field in a capsule.
    func fieldStyle(height: CGFloat = 36) -> some View {
        self
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 15)
            .frame(height: height)
            .background(Style.soft, in: Capsule())
    }

    /// A screen's margins inside the window.
    func screenMargins() -> some View { padding(.leading, 4).padding(.trailing, 24).padding(.bottom, 24) }
}

/// Groups glass shapes so they blend and morph together (`GlassEffectContainer` on macOS 26+).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: - Building blocks

/// A round badge with a symbol.
struct IconBadge: View {
    let symbol: String
    var color: Color = Style.black
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(color == Style.black ? Style.onBlack : .white)
            .frame(width: size, height: size)
            .background(color, in: Circle())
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

struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize()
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
            let edge = max(1.5, width * 0.011)
            let bezel = edge + max(2.5, width * 0.021)
            let radius = width * 0.145
            ZStack {
                // The metal band around the edge.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(AngularGradient(colors: [Color(white: 0.78), Color(white: 0.32), Color(white: 0.6), Color(white: 0.2),
                                                   Color(white: 0.7), Color(white: 0.36), Color(white: 0.78)], center: .center))
                RoundedRectangle(cornerRadius: radius - edge, style: .continuous)
                    .fill(Color.black)
                    .padding(edge)
                content
                    .frame(width: width - bezel * 2, height: height - bezel * 2)
                    .clipShape(RoundedRectangle(cornerRadius: radius - bezel, style: .continuous))
                Circle()
                    .fill(Color.black)
                    .overlay(Circle().fill(Color(hex: 0x2B3A6B).opacity(0.8)).padding(width * 0.013))
                    .frame(width: width * 0.044, height: width * 0.044)
                    .position(x: width / 2, y: bezel + width * 0.05)
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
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

    /// Quiet fills for people without a picture.
    static let soft: [Color] = [
        Color(light: 0xDCE2F1, dark: 0x333B55), Color(light: 0xCBE3D7, dark: 0x274A3B), Color(light: 0xEFE3D3, dark: 0x4A3D2C),
        Color(light: 0xE6DCF4, dark: 0x40345A), Color(light: 0xE7EFB8, dark: 0x454C22), Color(light: 0xF3D9D6, dark: 0x532F31),
        Color(light: 0xD3E8EE, dark: 0x274650),
    ]

    static func colors(for seed: String) -> [Color] { pairs[index(seed, pairs.count)] }
    static func soft(for seed: String) -> Color { soft[index(seed, soft.count)] }

    private static func index(_ seed: String, _ count: Int) -> Int {
        var hash: UInt64 = 5381
        for byte in seed.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return Int(hash % UInt64(count))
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
