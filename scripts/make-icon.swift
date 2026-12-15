// Renders the holo.connect app icon for macOS 14 and 15 into an .icns file (macOS 26 and later use
// Resources/AppIcon.icon; scripts/make-icon.sh rebuilds both): a little bento on the app's near-black. A
// phone (the left column) and a Mac (the bottom row) overlap, and the cell they share is lime.
// Usage: swift scripts/make-icon.swift <output-folder> [--png path-to-1024-preview.png]
import AppKit
import CoreGraphics

let args = CommandLine.arguments
let output = URL(fileURLWithPath: args.count > 1 ? args[1] : ".")
let previewPath: String? = args.firstIndex(of: "--png").flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil }

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
    ])!
}

/// A superellipse ("squircle"), the shape of macOS app icons.
func squircle(in rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = rect.midX + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = rect.midY + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

// MARK: The mark, in y-down units of the 1024 design grid
// (The menu bar's version, in Sources/HoloConnect/UI/Design/LogoMark.swift, has the same layout.)

let cell: CGFloat = 258, gap: CGFloat = 22, corner: CGFloat = 82
let side = cell * 2 + gap
let origin = CGPoint(x: 512 - side / 2, y: 508 - side / 2)

/// The phone takes the left column, the Mac the bottom row; the circle fills the cell that's left.
let phoneRect = CGRect(x: origin.x, y: origin.y, width: cell, height: side)
let macRect = CGRect(x: origin.x, y: origin.y + cell + gap, width: side, height: cell)
let phonePath = CGPath(roundedRect: phoneRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
let macPath = CGPath(roundedRect: macRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
let sharedPath = phonePath.intersection(macPath)
let circlePath = CGPath(ellipseIn: CGRect(x: origin.x + cell + gap, y: origin.y, width: cell, height: cell), transform: nil)
let camera = CGRect(x: phoneRect.midX - 19, y: phoneRect.minY + 37, width: 38, height: 38)

func render(_ px: Int) -> CGImage {
    let s = CGFloat(px)
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    // Work in y-down units of the 1024 design grid.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: s / 1024, y: -s / 1024)

    func fill(_ path: CGPath, _ hex: UInt32) {
        ctx.addPath(path)
        ctx.setFillColor(color(hex))
        ctx.fillPath()
    }

    // Completely flat: solid shapes, no shadows, gradients or highlights.
    fill(squircle(in: CGRect(x: 100, y: 96, width: 824, height: 824)), 0x0B0D13)

    // At the smallest sizes the mark is a little larger and loses its fine detail.
    let small = px <= 32
    if small {
        ctx.translateBy(x: 512, y: 508)
        ctx.scaleBy(x: 1.12, y: 1.12)
        ctx.translateBy(x: -512, y: -508)
    }
    fill(circlePath, 0xCBE3D7)
    fill(macPath, 0xDCE2F1)
    fill(phonePath, 0xFFFFFF)
    fill(sharedPath, 0xE4F77E)
    if !small { fill(CGPath(ellipseIn: camera, transform: nil), 0x0B0D13) }

    return ctx.makeImage()!
}

func png(_ image: CGImage) -> Data {
    NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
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
if !args.contains("--keep-iconset") { try? FileManager.default.removeItem(at: iconset) }
print(task.terminationStatus == 0 ? "Wrote \(output.appendingPathComponent("AppIcon.icns").path)" : "iconutil failed")
