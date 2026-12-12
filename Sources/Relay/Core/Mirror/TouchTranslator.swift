import CoreGraphics
import Foundation

/// Turns Mac pointer input into Android touches that behave like a real finger.
///
/// - A quick click is sent as an instant tap (down + up together), so however long
///   macOS takes to report the button release, Android never sees a long-press.
/// - Holding the button starts a genuine press after `holdDelay` (long-press menus still work).
/// - Moving past a few points while pressed turns the press into a drag.
/// - Two-finger trackpad swipes drive a virtual finger, but only once the fingers have
///   clearly moved, so resting fingers on the trackpad never press the screen.
/// - Pinch becomes a two-finger pinch; a two-finger double-tap becomes a double tap.
///
/// All coordinates are phone pixels. Not thread-safe: use from the main thread.
final class TouchTranslator {
    enum Phase { case began, changed, ended, cancelled }

    /// Current video size in phone pixels; touches are only accepted for this exact size.
    var screenSize: CGSize = .zero
    /// Phone pixels per Mac point, so thresholds feel the same at any window size.
    var pixelsPerPoint: CGFloat = 2
    var send: (Data) -> Void = { _ in }
    /// Whether the Mac's primary button is physically down right now. Used as a safety net:
    /// if a release event never arrives, the finger is still lifted on the phone.
    var isButtonPressed: () -> Bool = { true }

    var holdDelay: TimeInterval = 0.25
    var idleLift: TimeInterval = 0.22

    private static let clickPointer = UInt64(bitPattern: -2)
    private static let scrollPointer = UInt64(bitPattern: -3)
    private static let pinchA = UInt64(bitPattern: -4)
    private static let pinchB = UInt64(bitPattern: -5)

    private var dragSlop: CGFloat { 4 * pixelsPerPoint }
    private var scrollSlop: CGFloat { 6 * pixelsPerPoint }

    // MARK: Click, press and drag

    private struct Press {
        var start: CGPoint
        var current: CGPoint
        var sent = false
        var moved = false
    }

    private var press: Press?
    private var holdWork: DispatchWorkItem?

    func pointerDown(at point: CGPoint?) {
        releaseScroll()
        releasePinch()
        if let press, press.sent { touch(Android.motionUp, press.current, Self.clickPointer) } // a release we never saw
        cancelHold()
        guard let point, contains(point) else { press = nil; return }
        press = Press(start: point, current: point)
        let work = DispatchWorkItem { [weak self] in self?.holdElapsed() }
        holdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay, execute: work)
    }

    /// The button has been down for `holdDelay` with no release seen.
    private func holdElapsed() {
        guard let current = press, !current.sent else { return }
        if !isButtonPressed() {
            // Already released, but the release event never reached us: it was a tap.
            MirrorInputLog.shared.write("hold timer: button already up, release event missing → sending tap")
            commitPress()
            touch(Android.motionUp, current.start, Self.clickPointer)
            press = nil
            return
        }
        commitPress() // a genuine press & hold → long-press
    }

    /// While a finger is down, keep checking the real button state so it can never get stuck.
    private func watchRelease() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, let current = self.press, current.sent else { return }
            if self.isButtonPressed() {
                self.watchRelease()
            } else {
                MirrorInputLog.shared.write("watchdog: button up without a release event → lifting finger")
                self.touch(Android.motionUp, current.moved ? current.current : current.start, Self.clickPointer)
                self.press = nil
            }
        }
    }

    func pointerDragged(to point: CGPoint) {
        guard var current = press else { return }
        let p = clamped(point)
        current.current = p
        if !current.moved, hypot(p.x - current.start.x, p.y - current.start.y) >= dragSlop {
            current.moved = true
        }
        press = current
        guard current.moved else { return } // small wobble during a click: stay a tap
        if !current.sent { commitPress() }
        touch(Android.motionMove, p, Self.clickPointer)
    }

    func pointerUp(at point: CGPoint) {
        guard let current = press else { return }
        cancelHold()
        if !current.sent { commitPress() } // quick click: down and up back to back = a crisp tap
        touch(Android.motionUp, current.moved ? clamped(point) : current.start, Self.clickPointer)
        press = nil
    }

    private func commitPress() {
        guard var current = press, !current.sent else { return }
        cancelHold()
        current.sent = true
        press = current
        touch(Android.motionDown, current.start, Self.clickPointer)
        watchRelease()
    }

    private func cancelHold() {
        holdWork?.cancel()
        holdWork = nil
    }

    /// Two quick taps, e.g. for double-tap-to-zoom in Maps or Photos.
    func doubleTap(at point: CGPoint?) {
        guard press == nil, let point, contains(point) else { return }
        releaseScroll()
        touch(Android.motionDown, point, Self.clickPointer)
        touch(Android.motionUp, point, Self.clickPointer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard let self, self.press == nil else { return }
            self.touch(Android.motionDown, point, Self.clickPointer)
            self.touch(Android.motionUp, point, Self.clickPointer)
        }
    }

    // MARK: Two-finger swipe

    private var scrollFinger: CGPoint?
    private var scrollAnchor = CGPoint.zero
    private var scrollPending = CGPoint.zero
    private var idleWork: DispatchWorkItem?

    func scroll(_ phase: Phase, delta: CGPoint, cursor: CGPoint) {
        if phase == .ended || phase == .cancelled {
            releaseScroll()
            return
        }
        guard press == nil, pinch == nil, screenSize.width > 0 else { return }
        armIdleLift()

        guard scrollFinger != nil else {
            // Wait until the fingers have clearly moved: resting fingers produce tiny
            // jitter, and a finger held still on the phone becomes a long-press.
            scrollPending.x += delta.x
            scrollPending.y += delta.y
            guard hypot(scrollPending.x, scrollPending.y) >= scrollSlop else { return }
            let start = startPoint(near: cursor, travelling: scrollPending)
            scrollAnchor = start
            scrollFinger = start
            touch(Android.motionDown, start, Self.scrollPointer)
            // Deliver the whole accumulated movement at once, so Android immediately
            // sees a swipe rather than a press.
            let pending = scrollPending
            scrollPending = .zero
            moveScrollFinger(by: pending)
            return
        }
        moveScrollFinger(by: delta)
    }

    private func moveScrollFinger(by delta: CGPoint) {
        guard var finger = scrollFinger else { return }
        finger.x += delta.x
        finger.y += delta.y
        let w = screenSize.width, h = screenSize.height
        let safe = CGRect(x: w * 0.03, y: h * 0.03, width: w * 0.94, height: h * 0.94)
        if !safe.contains(finger) {
            // Out of glass: lift and put the finger back where it started, like re-gripping a list.
            let edge = CGPoint(x: min(max(finger.x, safe.minX), safe.maxX), y: min(max(finger.y, safe.minY), safe.maxY))
            touch(Android.motionMove, edge, Self.scrollPointer)
            touch(Android.motionUp, edge, Self.scrollPointer)
            finger = scrollAnchor
            touch(Android.motionDown, finger, Self.scrollPointer)
        }
        scrollFinger = finger
        touch(Android.motionMove, finger, Self.scrollPointer)
    }

    /// Puts the finger under the cursor, but away from the edges (Android's back, home and
    /// notification gestures live there) and with room to travel in the swipe's direction.
    private func startPoint(near cursor: CGPoint, travelling direction: CGPoint) -> CGPoint {
        let w = screenSize.width, h = screenSize.height
        var p = CGPoint(x: min(max(cursor.x, w * 0.1), w * 0.9), y: min(max(cursor.y, h * 0.12), h * 0.86))
        if abs(direction.y) >= abs(direction.x) {
            p.y = direction.y > 0 ? min(p.y, h * 0.35) : max(p.y, h * 0.65)
        } else {
            p.x = direction.x > 0 ? min(p.x, w * 0.35) : max(p.x, w * 0.65)
        }
        return p
    }

    /// If the gesture pauses (or its end event goes missing), lift the finger
    /// before Android's long-press timeout (~400 ms) can kick in.
    private func armIdleLift() {
        idleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.releaseScroll() }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleLift, execute: work)
    }

    private func releaseScroll() {
        idleWork?.cancel()
        idleWork = nil
        scrollPending = .zero
        guard let finger = scrollFinger else { return }
        touch(Android.motionUp, finger, Self.scrollPointer)
        scrollFinger = nil
    }

    // MARK: Pinch

    private var pinch: (center: CGPoint, spread: CGFloat)?

    func magnify(_ phase: Phase, magnification: CGFloat, center: CGPoint) {
        let shortSide = min(screenSize.width, screenSize.height)
        guard shortSide > 0 else { return }
        switch phase {
        case .began:
            releaseScroll()
            guard press == nil else { return }
            let c = CGPoint(x: min(max(center.x, screenSize.width * 0.2), screenSize.width * 0.8),
                            y: min(max(center.y, screenSize.height * 0.2), screenSize.height * 0.8))
            pinch = (c, shortSide * 0.25)
            let (a, b) = pinchPoints()
            touch(Android.motionDown, a, Self.pinchA)
            touch(Android.motionDown, b, Self.pinchB)
            magnify(.changed, magnification: magnification, center: center)
        case .changed:
            guard var current = pinch else { return }
            current.spread = min(max(current.spread * (1 + magnification), shortSide * 0.06), shortSide * 0.95)
            pinch = current
            let (a, b) = pinchPoints()
            touch(Android.motionMove, a, Self.pinchA)
            touch(Android.motionMove, b, Self.pinchB)
        case .ended, .cancelled:
            releasePinch()
        }
    }

    private func pinchPoints() -> (CGPoint, CGPoint) {
        guard let pinch else { return (.zero, .zero) }
        let offset = pinch.spread / 2 / 2.squareRoot()
        return (clamped(CGPoint(x: pinch.center.x - offset, y: pinch.center.y - offset)),
                clamped(CGPoint(x: pinch.center.x + offset, y: pinch.center.y + offset)))
    }

    private func releasePinch() {
        guard pinch != nil else { return }
        let (a, b) = pinchPoints()
        touch(Android.motionUp, b, Self.pinchB)
        touch(Android.motionUp, a, Self.pinchA)
        pinch = nil
    }

    // MARK: Everything

    /// Lifts every finger, e.g. when the window loses focus mid-gesture.
    func releaseAll() {
        cancelHold()
        if let current = press, current.sent { touch(Android.motionUp, current.current, Self.clickPointer) }
        press = nil
        releaseScroll()
        releasePinch()
    }

    // MARK: Helpers

    private func contains(_ p: CGPoint) -> Bool {
        p.x >= 0 && p.y >= 0 && p.x < screenSize.width && p.y < screenSize.height
    }

    private func clamped(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), max(screenSize.width - 1, 0)), y: min(max(p.y, 0), max(screenSize.height - 1, 0)))
    }

    private func touch(_ action: UInt8, _ point: CGPoint, _ pointer: UInt64) {
        guard screenSize.width > 0, screenSize.height > 0 else { return }
        let name = action == Android.motionDown ? "DOWN" : (action == Android.motionUp ? "UP" : "MOVE")
        MirrorInputLog.shared.write("  → \(name) pointer \(Int64(bitPattern: pointer)) at (\(Int(point.x)), \(Int(point.y))) screen \(Int(screenSize.width))x\(Int(screenSize.height))")
        let down = action != Android.motionUp
        send(ControlMessage.touch(action, pointer: pointer,
                                  x: Int32(point.x.rounded()), y: Int32(point.y.rounded()),
                                  width: UInt16(screenSize.width), height: UInt16(screenSize.height),
                                  pressure: down ? 1 : 0,
                                  actionButton: action == Android.motionMove ? 0 : Android.buttonPrimary,
                                  buttons: down ? Android.buttonPrimary : 0))
    }
}
