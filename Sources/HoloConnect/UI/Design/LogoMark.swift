import AppKit

/// The app icon's mark for the menu bar: two devices of four linked dots that share one. Same
/// construction as scripts/make-icon.swift, with fuller connectors for the small size.
enum LogoMark {
    @MainActor static let menuBarImage: NSImage = {
        let side: CGFloat = 16
        // Three dots and the two spaces between them fill the image.
        let neck = side * 0.052
        let pitch = (side - neck * 2) / (2 + 2 * (0.5.squareRoot() - 0.5))
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path(center: CGPoint(x: side / 2, y: side / 2), pitch: pitch, neck: neck))
            context.setFillColor(.black)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "holo.connect"
        return image
    }()

    /// `pitch` is the space between dots and `neck` half the thickness of a connector. The dots
    /// are sized so that the connectors around each hole are parts of one circle.
    private static func path(center: CGPoint, pitch: CGFloat, neck: CGFloat) -> CGPath {
        let radius = pitch * (0.5.squareRoot() - 0.5) + neck
        let hole = pitch / 2 - neck
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: center.x + x * pitch - r, y: center.y + y * pitch - r, width: r * 2, height: r * 2), transform: nil)
        }
        func square(_ x: CGFloat, _ y: CGFloat) -> CGPath {
            CGPath(rect: CGRect(x: center.x + x * pitch, y: center.y + y * pitch, width: pitch, height: pitch), transform: nil)
        }
        // Each device is a square with a hole in it, its edges bowed in to the same circle.
        var shape: CGPath = CGMutablePath()
        for corner: CGFloat in [-1, 0] {
            let middle = corner + 0.5
            let reach = radius * 0.5.squareRoot()
            var device = square(corner, corner)
            device = device.union(device.copy(strokingWithWidth: reach * 2, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
            for (x, y): (CGFloat, CGFloat) in [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)] {
                device = device.subtracting(circle(middle + x, middle + y, hole))
            }
            shape = shape.union(device)
        }
        for (x, y): (CGFloat, CGFloat) in [(-1, -1), (0, -1), (-1, 0), (0, 0), (1, 0), (0, 1), (1, 1)] { shape = shape.union(circle(x, y, radius)) }
        return shape
    }
}
