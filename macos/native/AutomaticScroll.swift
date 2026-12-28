import AppKit

/// A wheel tick is relative to the live pointer. Never assign the event's location or move the cursor.
struct AutomaticScroll {
    enum Step: Equatable { case wait, send, end, lostWindow }
    private(set) var waiting = true
    private var unchanged = 0

    static func event(size: CGSize, horizontal: Bool, reverse: Bool) -> CGEvent? {
        let span = horizontal ? size.width : size.height
        let distance = Int32(min(440, max(1, span * 0.42))) * (reverse ? 1 : -1)
        return CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: horizontal ? 2 : 1,
            wheel1: horizontal ? 0 : distance, wheel2: horizontal ? distance : 0, wheel3: 0)
    }

    // Use AppKit screen points throughout, also for displays above or left of the primary display.
    // Ignore the preview explicitly even when a full-screen selection puts it inside the capture.
    static func accepts(_ point: CGPoint, in area: CGRect, controls: CGRect, preview: CGRect) -> Bool {
        area.contains(point) && !controls.contains(point) && !preview.contains(point)
    }

    mutating func step(delta: Int, target: Int, underPointer: Int?, settled: Bool) -> Step {
        guard target > 0 else { return .lostWindow }
        guard settled, let underPointer else {
            waiting = true
            unchanged = 0
            return .wait
        }
        guard underPointer == target else { return .lostWindow }
        // Only images following a wheel event can be evidence that the page reached its end.
        unchanged = !waiting && delta == 0 ? unchanged + 1 : 0
        guard unchanged < 4 else { return .end }
        waiting = false
        return .send
    }
}
