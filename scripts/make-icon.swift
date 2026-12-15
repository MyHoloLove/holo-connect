// Draws the holo.connect app icon: two devices of four linked dots that share a dot, in near-black
// on lime. Completely flat. Run it through scripts/make-icon.sh.
//
// Writes:
//   <output>/AppIcon.icns                    for macOS 14 and 15
//   <output>/AppIcon.icon/Assets/mark.svg    the mark, for macOS 26 and later
//
// Usage: swift scripts/make-icon.swift <output-folder> [--png path-to-1024-preview.png]
import AppKit
import CoreGraphics
import SwiftUI

let args = CommandLine.arguments
let output = URL(fileURLWithPath: args.count > 1 ? args[1] : ".")
let previewPath: String? = args.firstIndex(of: "--png").flatMap { args.count > $0 + 1 ? args[$0 + 1] : nil }

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let lime: UInt32 = 0xE4F77E, ink: UInt32 = 0x0B0D13

func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, 1])!
}

// MARK: The mark
// (The menu bar draws the same one: Sources/HoloConnect/UI/Design/LogoMark.swift.)

/// Seven dots on a three-by-three grid, joined into two squares that share the middle one.
/// `pitch` is the space between dots and `neck` half the thickness of a connector. The dots are
/// sized so that the connectors around each hole are parts of one circle.
func mark(center: CGPoint, pitch: CGFloat, neck: CGFloat) -> CGPath {
    let radius = pitch * (0.5.squareRoot() - 0.5) + neck
    let hole = pitch / 2 - neck
    func at(_ x: Int, _ y: Int) -> CGPoint { CGPoint(x: center.x + CGFloat(x - 1) * pitch, y: center.y + CGFloat(y - 1) * pitch) }
    func circle(_ c: CGPoint, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil) }

    let dots = [(0, 0), (1, 0), (0, 1), (1, 1), (2, 1), (1, 2), (2, 2)]
    let links = [((0, 0), (1, 0)), ((0, 1), (1, 1)), ((0, 0), (0, 1)), ((1, 0), (1, 1)),
                 ((1, 1), (2, 1)), ((1, 2), (2, 2)), ((1, 1), (1, 2)), ((2, 1), (2, 2))]
    var shape: CGPath = CGMutablePath()
    for (x, y) in dots { shape = shape.union(circle(at(x, y), radius)) }
    for (a, b) in links {
        // A block between two dots, with a circle bitten out of each side.
        let p = at(a.0, a.1), q = at(b.0, b.1), across = p.y == q.y, half = pitch * 0.25
        let block = across ? CGRect(x: p.x, y: p.y - half, width: pitch, height: half * 2) : CGRect(x: p.x - half, y: p.y, width: half * 2, height: pitch)
        let mid = CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), d = pitch / 2
        var link = CGPath(rect: block, transform: nil)
        link = link.subtracting(circle(CGPoint(x: mid.x - (across ? 0 : d), y: mid.y - (across ? d : 0)), hole))
        link = link.subtracting(circle(CGPoint(x: mid.x + (across ? 0 : d), y: mid.y + (across ? d : 0)), hole))
        // Only the part between the dots' points of contact with those circles.
        let reach = radius * 0.5.squareRoot()
        link = link.intersection(CGPath(rect: across ? block.insetBy(dx: reach, dy: 0) : block.insetBy(dx: 0, dy: reach), transform: nil))
        shape = shape.union(link)
    }
    return shape
}

// MARK: Pictures (macOS 14 and 15)

func render(_ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Units of the 1024 design grid.
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)
    ctx.addPath(RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath)
    ctx.setFillColor(color(lime))
    ctx.fillPath()
    // Fuller connectors at the smallest sizes.
    let small = px <= 32
    ctx.addPath(mark(center: CGPoint(x: 512, y: 512), pitch: small ? 236 : 228, neck: small ? 32 : 20))
    ctx.setFillColor(color(ink))
    ctx.fillPath()
    return ctx.makeImage()!
}

func png(_ image: CGImage) -> Data {
    NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

if let previewPath {
    try! png(render(1024)).write(to: URL(fileURLWithPath: previewPath))
    print("Wrote preview \(previewPath)")
}

// MARK: Layer (macOS 26 and later)

func svg(_ path: CGPath) -> String {
    func n(_ p: CGPoint) -> String { String(format: "%.2f,%.2f", p.x, p.y) }
    var d = ""
    path.applyWithBlock { e in
        let p = e.pointee.points
        switch e.pointee.type {
        case .moveToPoint: d += "M\(n(p[0]))"
        case .addLineToPoint: d += "L\(n(p[0]))"
        case .addQuadCurveToPoint: d += "Q\(n(p[0])) \(n(p[1]))"
        case .addCurveToPoint: d += "C\(n(p[0])) \(n(p[1])) \(n(p[2]))"
        case .closeSubpath: d += "Z"
        @unknown default: break
        }
    }
    return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 1024 1024\"><path fill=\"#0B0D13\" fill-rule=\"evenodd\" d=\"\(d)\"/></svg>\n"
}

// Here the canvas is the tile itself, so the mark is scaled up to match.
let full: CGFloat = 1024 / 824
try! svg(mark(center: CGPoint(x: 512, y: 512), pitch: 228 * full, neck: 20 * full))
    .write(to: output.appendingPathComponent("AppIcon.icon/Assets/mark.svg"), atomically: true, encoding: .utf8)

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
