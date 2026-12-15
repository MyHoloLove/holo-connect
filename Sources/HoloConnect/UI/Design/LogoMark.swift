import AppKit

/// The app icon's mark in one color, for the menu bar: the phone is solid, the Mac and the
/// circle beside it are lighter. Same layout as scripts/make-icon.swift.
enum LogoMark {
    @MainActor static let menuBarImage: NSImage = {
        let side: CGFloat = 15
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            let cell = side * 0.48, gap = side * 0.04, corner = side * 0.15
            let phone = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: cell, height: side), xRadius: corner, yRadius: corner)
            let mac = NSBezierPath(roundedRect: NSRect(x: 0, y: cell + gap, width: side, height: cell), xRadius: corner, yRadius: corner)
            NSColor.black.withAlphaComponent(0.5).setFill()
            NSBezierPath(ovalIn: NSRect(x: cell + gap, y: 0, width: cell, height: cell)).fill()
            mac.fill()
            NSColor.black.setFill()
            phone.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "holo.connect"
        return image
    }()
}
