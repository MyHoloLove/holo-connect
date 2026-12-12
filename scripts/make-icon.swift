// Renders the holo.connect app icon (holographic foil squircle with a glass phone and orbit ring)
// into an .icns file.
// Usage: swift scripts/make-icon.swift <output-folder> [--png path-to-1024-preview.png]
import AppKit
import CoreGraphics

let args = CommandLine.arguments
let output = URL(fileURLWithPath: args.count > 1 ? args[1] : ".")
let previewPath: String? = args.firstIndex(of: "--png").flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil }

let space = CGColorSpace(name: CGColorSpace.displayP3)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
    ])!
}

func gradient(_ stops: [(UInt32, CGFloat, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { color($0.0, $0.1) } as CFArray, locations: stops.map(\.2))!
}

/// A superellipse ("squircle"), the shape of macOS app icons.
func squircle(in rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2, cx = rect.midX, cy = rect.midY
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

func roundedRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// A four-pointed sparkle.
func sparkle(center: CGPoint, size: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let r = size / 2, w = size * 0.09
    p.move(to: CGPoint(x: center.x, y: center.y + r))
    p.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + w, y: center.y + w))
    p.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x + w, y: center.y - w))
    p.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - w, y: center.y - w))
    p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x - w, y: center.y + w))
    p.closeSubpath()
    return p
}

func render(_ px: Int) -> CGImage {
    let s = CGFloat(px)
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    // Work in y-down units of the 1024 design grid.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: s / 1024, y: -s / 1024)

    let body = CGRect(x: 100, y: 96, width: 824, height: 824)
    let shape = squircle(in: body)

    // Soft drop shadow under the whole icon.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 28, color: color(0x2A1B5C, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0xE9D8FF))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()

    // 1. Base: lilac-pink to sky.
    ctx.drawLinearGradient(gradient([(0xF6C6FF, 1, 0), (0xC9C2FF, 1, 0.5), (0x9EE6FF, 1, 1)]),
                           start: CGPoint(x: 100, y: 96), end: CGPoint(x: 924, y: 920), options: [])

    // 2. Pastel blooms that give the foil its shifting colors.
    let blooms: [(CGFloat, CGFloat, CGFloat, UInt32, CGFloat)] = [
        (230, 230, 470, 0xFF9ED8, 0.95), // pink, top-left
        (800, 250, 400, 0xFFE3A1, 0.85), // soft gold, top-right
        (830, 820, 470, 0x8AF2D6, 0.90), // mint, bottom-right
        (200, 820, 450, 0x9CB6FF, 0.90), // periwinkle, bottom-left
        (520, 560, 380, 0xD9B2FF, 0.70), // lilac, center
    ]
    for (x, y, r, hex, a) in blooms {
        ctx.drawRadialGradient(gradient([(hex, a, 0), (hex, 0, 1)]), startCenter: CGPoint(x: x, y: y), startRadius: 0,
                               endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
    }

    // 3. Prismatic streaks: diagonal rainbow bands, like light on a holographic sticker.
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: -0.62)
    ctx.setBlendMode(.softLight)
    let prism = gradient([(0xFF7AC8, 0, 0), (0xFF7AC8, 0.9, 0.18), (0xFFE36E, 0.9, 0.36), (0x6EFFD2, 0.9, 0.54),
                          (0x6EC8FF, 0.9, 0.72), (0xB47AFF, 0.9, 0.86), (0xB47AFF, 0, 1)])
    for (offset, width) in [(-330.0, 210.0), (-40.0, 150.0), (250.0, 230.0)] as [(CGFloat, CGFloat)] {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: -900, y: offset, width: 1800, height: width))
        ctx.drawLinearGradient(prism, start: CGPoint(x: 0, y: offset), end: CGPoint(x: 0, y: offset + width), options: [])
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // A brighter, sharper iridescent line across the foil.
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: -0.62)
    ctx.setBlendMode(.screen)
    ctx.clip(to: CGRect(x: -900, y: -150, width: 1800, height: 46))
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 0, 0), (0xFFF6FF, 0.55, 0.5), (0xFFFFFF, 0, 1)]),
                           start: CGPoint(x: 0, y: -150), end: CGPoint(x: 0, y: -104), options: [])
    ctx.restoreGState()

    // 4. Glossy reflection across the top.
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: -60, y: -420, width: 1140, height: 900))
    ctx.clip()
    ctx.setBlendMode(.screen)
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 0.42, 0), (0xFFFFFF, 0.08, 0.75), (0xFFFFFF, 0, 1)]),
                           start: CGPoint(x: 512, y: 96), end: CGPoint(x: 512, y: 480), options: [])
    ctx.restoreGState()

    // 5. Glyph: a glass phone with an orbit ring passing behind and in front of it.
    let center = CGPoint(x: 512, y: 528)
    let ringAngle: CGFloat = -0.40
    let ring = CGRect(x: -330, y: -112, width: 660, height: 224)

    func strokeRingHalf(front: Bool, alpha: CGFloat, width: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: ringAngle)
        // Back half = above the ring's long axis, front half = below it.
        ctx.clip(to: front ? CGRect(x: -400, y: 0, width: 800, height: 200) : CGRect(x: -400, y: -200, width: 800, height: 200))
        ctx.addEllipse(in: ring)
        ctx.setLineWidth(width)
        ctx.setStrokeColor(color(0xFFFFFF, alpha))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Back half of the ring (behind the phone).
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 10, color: color(0x8C6BFF, 0.35))
    strokeRingHalf(front: false, alpha: 0.62, width: 20)
    ctx.restoreGState()

    // Phone body.
    let phone = CGRect(x: center.x - 152, y: center.y - 250, width: 304, height: 500)
    let phonePath = roundedRect(phone, 66)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 26), blur: 46, color: color(0x5B3DD8, 0.42))
    ctx.addPath(phonePath)
    ctx.setFillColor(color(0xFFFFFF, 0.96))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(phonePath)
    ctx.clip()
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 1, 0), (0xF1EAFF, 1, 1)]),
                           start: CGPoint(x: phone.minX, y: phone.minY), end: CGPoint(x: phone.maxX, y: phone.maxY), options: [])
    ctx.restoreGState()

    // Holographic screen.
    let screen = phone.insetBy(dx: 22, dy: 22)
    let screenPath = roundedRect(screen, 46)
    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()
    // A deep, glowing display so the pearly phone stands out from the pastel foil.
    ctx.drawLinearGradient(gradient([(0x5B47F5, 1, 0), (0x9A55F0, 1, 0.5), (0x3FA8F5, 1, 1)]),
                           start: CGPoint(x: screen.minX, y: screen.minY), end: CGPoint(x: screen.maxX, y: screen.maxY), options: [])
    ctx.drawRadialGradient(gradient([(0xFF8AD8, 0.9, 0), (0xFF8AD8, 0, 1)]),
                           startCenter: CGPoint(x: screen.minX + 70, y: screen.minY + 150), startRadius: 0,
                           endCenter: CGPoint(x: screen.minX + 70, y: screen.minY + 150), endRadius: 210, options: [])
    ctx.drawRadialGradient(gradient([(0xFFF1B8, 0.85, 0), (0xFFF1B8, 0, 1)]),
                           startCenter: CGPoint(x: screen.maxX - 40, y: screen.minY + 70), startRadius: 0,
                           endCenter: CGPoint(x: screen.maxX - 40, y: screen.minY + 70), endRadius: 230, options: [])
    ctx.drawRadialGradient(gradient([(0x7FF5D2, 0.8, 0), (0x7FF5D2, 0, 1)]),
                           startCenter: CGPoint(x: screen.minX + 30, y: screen.maxY - 60), startRadius: 0,
                           endCenter: CGPoint(x: screen.minX + 30, y: screen.maxY - 60), endRadius: 240, options: [])
    // Glass reflection on the screen.
    ctx.translateBy(x: screen.midX, y: screen.midY)
    ctx.rotate(by: -0.62)
    ctx.setBlendMode(.screen)
    ctx.clip(to: CGRect(x: -400, y: -300, width: 800, height: 170))
    ctx.drawLinearGradient(gradient([(0xFFFFFF, 0, 0), (0xFFFFFF, 0.38, 0.5), (0xFFFFFF, 0, 1)]),
                           start: CGPoint(x: 0, y: -300), end: CGPoint(x: 0, y: -130), options: [])
    ctx.restoreGState()
    // Front camera.
    ctx.addEllipse(in: CGRect(x: center.x - 12, y: screen.minY + 22, width: 24, height: 24))
    ctx.setFillColor(color(0xFFFFFF, 0.9))
    ctx.fillPath()
    // Phone rim.
    ctx.addPath(phonePath)
    ctx.setLineWidth(3)
    ctx.setStrokeColor(color(0xFFFFFF, 0.9))
    ctx.strokePath()

    // Front half of the ring (over the phone).
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 16, color: color(0x5B3DD8, 0.35))
    strokeRingHalf(front: true, alpha: 0.98, width: 22)
    ctx.restoreGState()

    // Sparkles.
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 14, color: color(0xFFFFFF, 0.9))
    ctx.addPath(sparkle(center: CGPoint(x: 790, y: 270), size: 96))
    ctx.addPath(sparkle(center: CGPoint(x: 250, y: 735), size: 58))
    ctx.addPath(sparkle(center: CGPoint(x: 845, y: 395), size: 34))
    ctx.setFillColor(color(0xFFFFFF, 0.97))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState() // end clip to squircle

    // 6. Light rim around the edge.
    ctx.addPath(shape)
    ctx.setLineWidth(5)
    ctx.setStrokeColor(color(0xFFFFFF, 0.55))
    ctx.strokePath()

    return ctx.makeImage()!
}

func png(_ image: CGImage) -> Data {
    let rep = NSBitmapImageRep(cgImage: image)
    return rep.representation(using: .png, properties: [:])!
}

if let previewPath {
    try! png(render(1024)).write(to: URL(fileURLWithPath: previewPath))
    print("Wrote preview \(previewPath)")
}

let iconset = output.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! png(render(size)).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try! png(render(size * 2)).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output.appendingPathComponent("AppIcon.icns").path]
try! task.run()
task.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(task.terminationStatus == 0 ? "Wrote \(output.appendingPathComponent("AppIcon.icns").path)" : "iconutil failed")
