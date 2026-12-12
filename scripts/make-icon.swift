// Renders Relay's app icon into an .icns file.
// Usage: swift scripts/make-icon.swift <output-folder>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = output.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func symbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(.init(paletteColors: [.white]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(config)!
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)

    // macOS icon grid: the squircle sits inside a ~10% margin.
    let inset = s * 100 / 1024
    let rect = NSRect(x: inset, y: inset * 1.15, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    shadow.set()
    NSColor.black.setFill()
    squircle.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Android green flowing into Apple blue.
    let gradient = NSGradient(colors: [
        NSColor(srgbRed: 0.24, green: 0.86, blue: 0.52, alpha: 1),
        NSColor(srgbRed: 0.07, green: 0.62, blue: 0.78, alpha: 1),
        NSColor(srgbRed: 0.18, green: 0.32, blue: 0.95, alpha: 1),
    ])!
    gradient.draw(in: squircle, angle: -55)

    // Soft top highlight.
    NSGraphicsContext.saveGraphicsState()
    squircle.addClip()
    let highlight = NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
    highlight.draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Phone + waves glyph.
    let phone = symbol("smartphone", pointSize: s * 0.40, weight: .regular)
    let waves = symbol("wave.3.right", pointSize: s * 0.20, weight: .semibold)
    let phoneSize = phone.size
    let wavesSize = waves.size
    let gap = -s * 0.035
    let total = phoneSize.width + gap + wavesSize.width
    let originX = rect.midX - total / 2
    phone.draw(in: NSRect(x: originX, y: rect.midY - phoneSize.height / 2, width: phoneSize.width, height: phoneSize.height))
    waves.draw(in: NSRect(x: originX + phoneSize.width + gap, y: rect.midY - wavesSize.height / 2,
                          width: wavesSize.width, height: wavesSize.height),
               from: .zero, operation: .sourceOver, fraction: 0.9)

    // Hairline edge.
    NSColor.white.withAlphaComponent(0.25).setStroke()
    squircle.lineWidth = max(1, s / 512)
    squircle.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output.appendingPathComponent("AppIcon.icns").path]
try! task.run()
task.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(task.terminationStatus == 0 ? "Wrote \(output.appendingPathComponent("AppIcon.icns").path)" : "iconutil failed")
