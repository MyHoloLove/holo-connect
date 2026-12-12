import CoreGraphics
import Foundation
import ImageIO

// Turns Android drawables (adaptive icons, vectors, bitmaps…) into a CGImage.
// Resolution is async (files are fetched from the phone); drawing is synchronous.

enum Paint {
    case solid(CGColor)
    case linear(start: CGPoint, end: CGPoint, colors: [CGColor], locations: [CGFloat])
    case radial(center: CGPoint, radius: CGFloat, colors: [CGColor], locations: [CGFloat])

    var firstColor: CGColor {
        switch self {
        case .solid(let c): return c
        case .linear(_, _, let colors, _), .radial(_, _, let colors, _): return colors.first ?? CGColor(gray: 0, alpha: 1)
        }
    }
}

struct VectorPath {
    let path: CGPath
    var fill: Paint?
    var stroke: Paint?
    var strokeWidth: CGFloat
    var lineCap: CGLineCap
    var lineJoin: CGLineJoin
    var evenOdd: Bool
    var fillAlpha: CGFloat
    var strokeAlpha: CGFloat
}

enum VectorItem {
    case group(VectorGroup)
    case path(VectorPath)
    case clip(CGPath)
}

struct VectorGroup {
    var transform: CGAffineTransform = .identity
    var items: [VectorItem] = []
}

struct VectorImage {
    let viewport: CGSize
    let alpha: CGFloat
    let root: VectorGroup
}

indirect enum Drawable {
    case color(CGColor)
    case bitmap(CGImage)
    case vector(VectorImage)
    case inset(Drawable, CGFloat)
    case layers([Drawable])
    case adaptive(background: Drawable?, foreground: Drawable?)
}

final class IconResolver {
    let resources: ResourceSet
    private let fetch: (ResolvedValue) async -> Data?

    init(resources: ResourceSet, fetch: @escaping (ResolvedValue) async -> Data?) {
        self.resources = resources
        self.fetch = fetch
    }

    // MARK: Entry points

    /// Renders the app icon. `fullBleed` is true for adaptive icons, which the UI masks to a squircle.
    func icon(_ id: UInt32, size: Int) async -> (image: CGImage, fullBleed: Bool)? {
        let values = resources.concrete(id)
        let xmlFiles = values.filter(\.isXMLFile).sorted { $0.sdk > $1.sdk }

        // 1. Adaptive icon (Android 8+), drawn full-bleed so it can take the Mac's icon shape.
        var otherXML: [XMLNode] = []
        for file in xmlFiles {
            guard let data = await fetch(file), let node = BinaryXML.parse(data) else { continue }
            if node.name == "adaptive-icon" {
                if let drawable = await drawable(node: node, depth: 0), let image = Self.render(drawable, size: size) {
                    return (image, true)
                }
            } else {
                otherXML.append(node)
            }
        }
        // 2. Classic pre-rendered bitmap icon.
        if let raster = Self.bestRaster(values), let data = await fetch(raster), let image = Self.decode(data) {
            return (image, false)
        }
        // 3. Any other drawable XML (vector, layer-list…).
        for node in otherXML {
            if let drawable = await drawable(node: node, depth: 0), let image = Self.render(drawable, size: size) {
                return (image, false)
            }
        }
        return nil
    }

    func label(_ attribute: XMLAttribute?) -> String? {
        guard let attribute else { return nil }
        if attribute.value.isReference { return resources.string(attribute.value.data) }
        return attribute.raw
    }

    // MARK: Drawables

    private func drawable(id: UInt32, depth: Int) async -> Drawable? {
        guard depth < 8 else { return nil }
        let values = resources.concrete(id)
        if let color = values.first(where: { $0.value.isColor }) {
            return .color(Self.color(color.value.argb))
        }
        if let raster = Self.bestRaster(values), let data = await fetch(raster), let image = Self.decode(data) {
            return .bitmap(image)
        }
        for file in values.filter(\.isXMLFile).sorted(by: { $0.sdk > $1.sdk }) {
            if let data = await fetch(file), let node = BinaryXML.parse(data), let drawable = await drawable(node: node, depth: depth + 1) {
                return drawable
            }
        }
        return nil
    }

    private func drawable(value: ResValue, depth: Int) async -> Drawable? {
        if value.isColor { return .color(Self.color(value.argb)) }
        if value.isReference { return await drawable(id: value.data, depth: depth) }
        return nil
    }

    /// A drawable from either a `drawable=` attribute or the element's first child.
    private func drawable(in node: XMLNode, attribute: String, depth: Int) async -> Drawable? {
        if let value = node.attribute(attribute)?.value, let drawable = await drawable(value: value, depth: depth + 1) {
            return drawable
        }
        for child in node.children {
            if let drawable = await drawable(node: child, depth: depth + 1) { return drawable }
        }
        return nil
    }

    private func drawable(node: XMLNode, depth: Int) async -> Drawable? {
        guard depth < 8 else { return nil }
        switch node.name {
        case "adaptive-icon":
            let background = await node.child("background").asyncMap { await self.drawable(in: $0, attribute: "drawable", depth: depth) }
            let foreground = await node.child("foreground").asyncMap { await self.drawable(in: $0, attribute: "drawable", depth: depth) }
            guard background != nil || foreground != nil else { return nil }
            return .adaptive(background: background, foreground: foreground)

        case "vector":
            return await vector(node).map(Drawable.vector)

        case "bitmap", "nine-patch":
            guard let value = node.attribute("src")?.value else { return nil }
            return await drawable(value: value, depth: depth + 1)

        case "inset":
            guard let inner = await drawable(in: node, attribute: "drawable", depth: depth) else { return nil }
            let inset = node.attribute("inset") ?? node.attribute("insetLeft")
            return .inset(inner, inset.map { Self.insetFraction($0.value) } ?? 0)

        case "layer-list":
            var layers: [Drawable] = []
            for item in node.children where item.name == "item" {
                if let layer = await drawable(in: item, attribute: "drawable", depth: depth) { layers.append(layer) }
            }
            return layers.isEmpty ? nil : .layers(layers)

        case "selector", "level-list", "animated-selector", "ripple", "animated-vector":
            if let value = node.attribute("drawable")?.value, let d = await drawable(value: value, depth: depth + 1) { return d }
            for item in node.children {
                if let d = await drawable(in: item, attribute: "drawable", depth: depth) { return d }
            }
            return nil

        case "shape":
            if let solid = node.child("solid"), let value = solid.attribute("color")?.value, let paint = await paint(value, depth: depth) {
                return .color(paint.firstColor)
            }
            if let gradient = node.child("gradient"), let value = gradient.attribute("startColor")?.value, let paint = await paint(value, depth: depth) {
                return .color(paint.firstColor)
            }
            return nil

        case "color":
            guard let value = node.attribute("color")?.value, let paint = await paint(value, depth: depth) else { return nil }
            return .color(paint.firstColor)

        default:
            return nil
        }
    }

    // MARK: Colors & gradients

    private func paint(_ value: ResValue, depth: Int) async -> Paint? {
        if value.isColor { return .solid(Self.color(value.argb)) }
        guard value.isReference, depth < 8 else { return nil }
        let values = resources.concrete(value.data)
        if let color = values.first(where: { $0.value.isColor }) {
            return .solid(Self.color(color.value.argb))
        }
        for file in values.filter(\.isXMLFile) {
            guard let data = await fetch(file), let node = BinaryXML.parse(data) else { continue }
            if node.name == "gradient" { return await gradient(node, depth: depth + 1) }
            if node.name == "selector" {
                for item in node.children {
                    if let color = item.attribute("color")?.value, let paint = await paint(color, depth: depth + 1) {
                        return paint
                    }
                }
            }
        }
        return nil
    }

    private func gradient(_ node: XMLNode, depth: Int) async -> Paint? {
        var colors: [CGColor] = []
        var offsets: [CGFloat?] = []
        for item in node.children where item.name == "item" {
            if let value = item.attribute("color")?.value, let paint = await paint(value, depth: depth) {
                colors.append(paint.firstColor)
                offsets.append(item.attribute("offset")?.value.number)
            }
        }
        if colors.isEmpty {
            for key in ["startColor", "centerColor", "endColor"] {
                if let value = node.attribute(key)?.value, let paint = await paint(value, depth: depth) {
                    colors.append(paint.firstColor)
                    offsets.append(nil)
                }
            }
        }
        guard let first = colors.first else { return nil }
        guard colors.count > 1 else { return .solid(first) }

        let locations: [CGFloat] = offsets.contains(where: { $0 == nil })
            ? colors.indices.map { CGFloat($0) / CGFloat(colors.count - 1) }
            : offsets.map { $0 ?? 0 }

        func number(_ key: String) -> CGFloat { node.attribute(key)?.value.number ?? 0 }
        switch node.attribute("type")?.value.data ?? 0 {
        case 0:
            return .linear(start: CGPoint(x: number("startX"), y: number("startY")),
                           end: CGPoint(x: number("endX"), y: number("endY")),
                           colors: colors, locations: locations)
        case 1:
            return .radial(center: CGPoint(x: number("centerX"), y: number("centerY")),
                           radius: number("gradientRadius"), colors: colors, locations: locations)
        default:
            return .solid(first) // sweep gradients: closest simple approximation
        }
    }

    // MARK: Vectors

    private func vector(_ node: XMLNode) async -> VectorImage? {
        let width = node.attribute("viewportWidth")?.value.number ?? 24
        let height = node.attribute("viewportHeight")?.value.number ?? 24
        guard width > 0, height > 0 else { return nil }
        let root = await group(node, isRoot: true)
        return VectorImage(viewport: CGSize(width: width, height: height),
                           alpha: node.attribute("alpha")?.value.number ?? 1,
                           root: root)
    }

    private func group(_ node: XMLNode, isRoot: Bool) async -> VectorGroup {
        var group = VectorGroup()
        if !isRoot {
            func number(_ key: String, _ fallback: CGFloat) -> CGFloat { node.attribute(key)?.value.number ?? fallback }
            let pivotX = number("pivotX", 0)
            let pivotY = number("pivotY", 0)
            // Same order as Android's VGroup: un-pivot, scale, rotate, then translate back.
            group.transform = CGAffineTransform(translationX: -pivotX, y: -pivotY)
                .concatenating(CGAffineTransform(scaleX: number("scaleX", 1), y: number("scaleY", 1)))
                .concatenating(CGAffineTransform(rotationAngle: number("rotation", 0) * .pi / 180))
                .concatenating(CGAffineTransform(translationX: number("translateX", 0) + pivotX, y: number("translateY", 0) + pivotY))
        }
        for child in node.children {
            switch child.name {
            case "group":
                group.items.append(.group(await self.group(child, isRoot: false)))
            case "path":
                guard let data = pathData(child) else { continue }
                var path = VectorPath(path: PathData.parse(data), fill: nil, stroke: nil,
                                      strokeWidth: child.attribute("strokeWidth")?.value.number ?? 0,
                                      lineCap: .butt, lineJoin: .miter,
                                      evenOdd: (child.attribute("fillType")?.value.data ?? 0) == 1,
                                      fillAlpha: child.attribute("fillAlpha")?.value.number ?? 1,
                                      strokeAlpha: child.attribute("strokeAlpha")?.value.number ?? 1)
                if let value = child.attribute("fillColor")?.value { path.fill = await paint(value, depth: 0) }
                if let value = child.attribute("strokeColor")?.value { path.stroke = await paint(value, depth: 0) }
                switch child.attribute("strokeLineCap")?.value.data ?? 0 {
                case 1: path.lineCap = .round
                case 2: path.lineCap = .square
                default: break
                }
                switch child.attribute("strokeLineJoin")?.value.data ?? 0 {
                case 1: path.lineJoin = .round
                case 2: path.lineJoin = .bevel
                default: break
                }
                group.items.append(.path(path))
            case "clip-path":
                if let data = pathData(child) { group.items.append(.clip(PathData.parse(data))) }
            default:
                break
            }
        }
        return group
    }

    private func pathData(_ node: XMLNode) -> String? {
        guard let attribute = node.attribute("pathData") else { return nil }
        if attribute.value.isReference { return resources.string(attribute.value.data) }
        return attribute.raw
    }

    // MARK: Helpers

    static func bestRaster(_ values: [ResolvedValue]) -> ResolvedValue? {
        values.filter(\.isRasterFile).max { $0.densityRank < $1.densityRank }
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func color(_ argb: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((argb >> 16) & 0xFF) / 255,
                green: CGFloat((argb >> 8) & 0xFF) / 255,
                blue: CGFloat(argb & 0xFF) / 255,
                alpha: CGFloat((argb >> 24) & 0xFF) / 255)
    }

    /// Insets are fractions ("16%") or dp measured against the 108dp adaptive layer.
    private static func insetFraction(_ value: ResValue) -> CGFloat {
        guard let number = value.number else { return 0 }
        return value.type == ResValue.dimension ? number / 108 : number
    }

    // MARK: Drawing

    static func render(_ drawable: Drawable, size: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Android draws y-down; flip so path coordinates can be used as-is.
        ctx.translateBy(x: 0, y: CGFloat(size))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        draw(drawable, in: CGRect(x: 0, y: 0, width: size, height: size), ctx)
        return ctx.makeImage()
    }

    private static func draw(_ drawable: Drawable, in rect: CGRect, _ ctx: CGContext) {
        switch drawable {
        case .color(let color):
            ctx.setFillColor(color)
            ctx.fill(rect)
        case .bitmap(let image):
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
            ctx.restoreGState()
        case .vector(let vector):
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: rect.width / vector.viewport.width, y: rect.height / vector.viewport.height)
            drawGroup(vector.root, alpha: vector.alpha, ctx)
            ctx.restoreGState()
        case .inset(let inner, let fraction):
            draw(inner, in: rect.insetBy(dx: rect.width * fraction, dy: rect.height * fraction), ctx)
        case .layers(let layers):
            for layer in layers { draw(layer, in: rect, ctx) }
        case .adaptive(let background, let foreground):
            // Layers are 108dp; the visible icon is the middle 72dp.
            ctx.saveGState()
            ctx.clip(to: rect)
            let layer = rect.insetBy(dx: -rect.width * 0.25, dy: -rect.height * 0.25)
            draw(background ?? .color(CGColor(gray: 1, alpha: 1)), in: layer, ctx)
            if let foreground { draw(foreground, in: layer, ctx) }
            ctx.restoreGState()
        }
    }

    private static func drawGroup(_ group: VectorGroup, alpha: CGFloat, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.concatenate(group.transform)
        for item in group.items {
            switch item {
            case .group(let child):
                drawGroup(child, alpha: alpha, ctx)
            case .clip(let path):
                ctx.addPath(path)
                ctx.clip()
            case .path(let path):
                if let fill = path.fill {
                    fillPaint(fill, path: path.path, evenOdd: path.evenOdd, alpha: alpha * path.fillAlpha, ctx)
                }
                if let stroke = path.stroke, path.strokeWidth > 0 {
                    let outline = path.path.copy(strokingWithWidth: path.strokeWidth, lineCap: path.lineCap,
                                                 lineJoin: path.lineJoin, miterLimit: 4)
                    fillPaint(stroke, path: outline, evenOdd: false, alpha: alpha * path.strokeAlpha, ctx)
                }
            }
        }
        ctx.restoreGState()
    }

    private static func fillPaint(_ paint: Paint, path: CGPath, evenOdd: Bool, alpha: CGFloat, _ ctx: CGContext) {
        func faded(_ c: CGColor) -> CGColor { c.copy(alpha: c.alpha * alpha) ?? c }
        let rule: CGPathFillRule = evenOdd ? .evenOdd : .winding
        ctx.saveGState()
        ctx.addPath(path)
        switch paint {
        case .solid(let color):
            ctx.setFillColor(faded(color))
            ctx.fillPath(using: rule)
        case .linear(let start, let end, let colors, let locations):
            ctx.clip(using: rule)
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors.map(faded) as CFArray, locations: locations) {
                ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        case .radial(let center, let radius, let colors, let locations):
            ctx.clip(using: rule)
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors.map(faded) as CFArray, locations: locations) {
                ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                                       options: [.drawsAfterEndLocation])
            }
        }
        ctx.restoreGState()
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T?) async -> T? {
        guard let value = self else { return nil }
        return await transform(value)
    }
}

// MARK: - SVG-style path data

enum PathData {
    static func parse(_ string: String) -> CGPath {
        let path = CGMutablePath()
        let chars = Array(string.utf8)
        var i = 0

        func skipSeparators() {
            while i < chars.count, chars[i] == 0x20 || chars[i] == 0x2C || chars[i] == 0x09 || chars[i] == 0x0A || chars[i] == 0x0D { i += 1 }
        }

        func number() -> CGFloat? {
            skipSeparators()
            guard i < chars.count else { return nil }
            let start = i
            if chars[i] == 0x2B || chars[i] == 0x2D { i += 1 } // + -
            var sawDigit = false
            var sawDot = false
            var sawExponent = false
            while i < chars.count {
                let c = chars[i]
                if c >= 0x30 && c <= 0x39 {
                    sawDigit = true
                    i += 1
                } else if c == 0x2E && !sawDot && !sawExponent {
                    sawDot = true
                    i += 1
                } else if (c == 0x65 || c == 0x45) && sawDigit && !sawExponent {
                    sawExponent = true
                    i += 1
                    if i < chars.count, chars[i] == 0x2B || chars[i] == 0x2D { i += 1 }
                } else {
                    break
                }
            }
            guard sawDigit, let value = Double(String(decoding: chars[start..<i], as: UTF8.self)) else {
                i = start
                return nil
            }
            return CGFloat(value)
        }

        func flag() -> Bool? {
            skipSeparators()
            guard i < chars.count, chars[i] == 0x30 || chars[i] == 0x31 else { return nil }
            defer { i += 1 }
            return chars[i] == 0x31
        }

        var command: UInt8 = 0
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCubic: CGPoint?
        var lastQuad: CGPoint?

        while true {
            skipSeparators()
            guard i < chars.count else { break }
            let c = chars[i]
            if (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) {
                command = c
                i += 1
            } else if command == 0 || command == 0x5A || command == 0x7A {
                i += 1 // stray number: skip it
                continue
            }

            let relative = command >= 0x61
            let base = relative ? current : .zero
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: base.x + x, y: base.y + y) }
            var cubic: CGPoint?
            var quad: CGPoint?

            switch command | 0x20 { // lowercase
            case 0x6D: // m
                guard let x = number(), let y = number() else { i += 1; continue }
                current = point(x, y)
                subpathStart = current
                path.move(to: current)
                command = relative ? 0x6C : 0x4C // following pairs are line-tos
            case 0x6C: // l
                guard let x = number(), let y = number() else { i += 1; continue }
                current = point(x, y)
                path.addLine(to: current)
            case 0x68: // h
                guard let x = number() else { i += 1; continue }
                current = CGPoint(x: relative ? current.x + x : x, y: current.y)
                path.addLine(to: current)
            case 0x76: // v
                guard let y = number() else { i += 1; continue }
                current = CGPoint(x: current.x, y: relative ? current.y + y : y)
                path.addLine(to: current)
            case 0x63: // c
                guard let x1 = number(), let y1 = number(), let x2 = number(), let y2 = number(),
                      let x = number(), let y = number() else { i += 1; continue }
                let c2 = point(x2, y2)
                current = point(x, y)
                path.addCurve(to: current, control1: point(x1, y1), control2: c2)
                cubic = c2
            case 0x73: // s
                guard let x2 = number(), let y2 = number(), let x = number(), let y = number() else { i += 1; continue }
                let c1 = lastCubic.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let c2 = point(x2, y2)
                current = point(x, y)
                path.addCurve(to: current, control1: c1, control2: c2)
                cubic = c2
            case 0x71: // q
                guard let x1 = number(), let y1 = number(), let x = number(), let y = number() else { i += 1; continue }
                let c1 = point(x1, y1)
                current = point(x, y)
                path.addQuadCurve(to: current, control: c1)
                quad = c1
            case 0x74: // t
                guard let x = number(), let y = number() else { i += 1; continue }
                let c1 = lastQuad.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                current = point(x, y)
                path.addQuadCurve(to: current, control: c1)
                quad = c1
            case 0x61: // a
                guard let rx = number(), let ry = number(), let rotation = number(),
                      let large = flag(), let sweep = flag(), let x = number(), let y = number() else { i += 1; continue }
                let end = point(x, y)
                addArc(path, from: current, to: end, rx: rx, ry: ry, rotation: rotation, largeArc: large, sweep: sweep)
                current = end
            case 0x7A: // z
                path.closeSubpath()
                current = subpathStart
            default:
                i += 1
            }
            lastCubic = cubic
            lastQuad = quad
        }
        return path
    }

    /// Endpoint-parameterized elliptical arc → cubic Béziers (SVG spec, appendix F.6).
    private static func addArc(_ path: CGMutablePath, from p0: CGPoint, to p1: CGPoint,
                               rx: CGFloat, ry: CGFloat, rotation: CGFloat, largeArc: Bool, sweep: Bool) {
        guard p0 != p1 else { return }
        var rx = abs(rx)
        var ry = abs(ry)
        guard rx > 0, ry > 0 else { path.addLine(to: p1); return }

        let phi = rotation * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2
        let dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy

        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda)
            ry *= sqrt(lambda)
        }
        let numerator = max(0, rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1)
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coefficient = denominator == 0 ? 0 : sqrt(numerator / denominator)
        if largeArc == sweep { coefficient = -coefficient }
        let cx1 = coefficient * (rx * y1 / ry)
        let cy1 = coefficient * -(ry * x1 / rx)
        let cx = cosPhi * cx1 - sinPhi * cy1 + (p0.x + p1.x) / 2
        let cy = sinPhi * cx1 + cosPhi * cy1 + (p0.y + p1.y) / 2

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let length = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
            guard length > 0 else { return 0 }
            let a = acos(max(-1, min(1, (ux * vx + uy * vy) / length)))
            return ux * vy - uy * vx < 0 ? -a : a
        }
        let startAngle = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var sweepAngle = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && sweepAngle > 0 { sweepAngle -= 2 * .pi }
        if sweep && sweepAngle < 0 { sweepAngle += 2 * .pi }

        let segments = max(1, Int(ceil(abs(sweepAngle) / (.pi / 2))))
        let delta = sweepAngle / CGFloat(segments)
        let t = 4.0 / 3.0 * tan(delta / 4)
        func onEllipse(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * x * cosPhi - ry * y * sinPhi, y: cy + rx * x * sinPhi + ry * y * cosPhi)
        }
        var theta = startAngle
        for _ in 0..<segments {
            let cos1 = cos(theta), sin1 = sin(theta)
            let cos2 = cos(theta + delta), sin2 = sin(theta + delta)
            path.addCurve(to: onEllipse(cos2, sin2),
                          control1: onEllipse(cos1 - t * sin1, sin1 + t * cos1),
                          control2: onEllipse(cos2 + t * sin2, sin2 - t * cos2))
            theta += delta
        }
    }
}
