import Jynx

/// Turns a finger that moves up or down into scrolling, for one live UI.
///
/// A finger that goes down is a press like any other, until it has moved a little way up or
/// down. Then, if something under it scrolls and the control it pressed has no use for the drag
/// (see `PlaceableLayer.usesDrags`), the press is cancelled and the content follows the finger.
/// If it is moving when let go, the content goes on and slows down. A touch then only stops it.
@MainActor
final class TouchScrolling {
    /// How far a finger can move and still be a tap, in points.
    static let slack = 10.0
    /// Seconds for the speed to fall to about a third.
    static let slowing = 0.325

    /// Whether the pressed control uses the drag itself.
    var isDragUsed: () -> Bool = { false }
    var cancelPress: () -> Void = {}

    private enum Phase { case up, pressed, scrolling }
    private var phase = Phase.up
    private var start = (x: 0.0, y: 0.0)
    private var lastY = 0.0
    /// Where the finger was in the last tenth of a second.
    private var recent: [(time: ContinuousClock.Instant, y: Double)] = []

    /// Pixels per second of the content after the finger is lifted, and what scrolls it.
    private(set) var speed = 0.0
    private var scroll: (ScrollEvent) -> Bool = { _ in false }
    private let frames: FrameScheduler
    private var animation: AnimationToken?

    init(_ frames: FrameScheduler) { self.frames = frames }

    /// Follows `event`. Returns true if it is part of the scrolling, and so for nothing else.
    /// `scroll` returns whether something at its position scrolled.
    func takes(_ event: InputEvent, at time: ContinuousClock.Instant, pixelsPerPoint: Double, scroll: @escaping (ScrollEvent) -> Bool) -> Bool {
        switch event {
        case .pointerDown(let p) where p.isTouch && p.button == .primary:
            phase = speed == 0 ? .pressed : .scrolling
            stop()
            start = (p.x, p.y)
            lastY = p.y
            recent = [(time, p.y)]
            return phase == .scrolling
        case .pointerMove(let p) where phase != .up:
            recent.removeAll { time - $0.time > .milliseconds(100) }
            recent.append((time, p.y))
            if phase == .pressed {
                let dx = abs(p.x - start.x), dy = abs(p.y - start.y)
                guard dy > Self.slack * pixelsPerPoint, dy > dx, !isDragUsed() else { return false }
            }
            let isScrolling = scroll(ScrollEvent(x: start.x, y: start.y, dx: 0, dy: lastY - p.y))
            if phase == .pressed {
                guard isScrolling else { return false }
                phase = .scrolling
                cancelPress()
            }
            lastY = p.y
            return true
        case .pointerUp(let p) where phase != .up && p.button == .primary:
            recent.removeAll { time - $0.time > .milliseconds(100) }
            if phase == .scrolling, let first = recent.first, let last = recent.last, last.time > first.time {
                let speed = (first.y - last.y) / ((time - first.time) / .seconds(1))
                if abs(speed) > 50 * pixelsPerPoint {
                    self.speed = speed
                    self.scroll = scroll
                    animation = frames.beginAnimation()
                }
            }
            phase = .up
            return false  // whatever was pressed has to know that it is over
        case .pointerExit:
            phase = .up
            return false
        case .pointerDown, .scroll:
            stop()
            return false
        default:
            return false
        }
    }

    /// Goes on scrolling after the finger is lifted. `delta` is the time since the last frame.
    func update(_ delta: Double) {
        guard speed != 0 else { return }
        let time = min(delta, 0.05)
        speed /= 1 + time / Self.slowing
        let isScrolling = scroll(ScrollEvent(x: start.x, y: start.y, dx: 0, dy: speed * time))
        if !isScrolling || abs(speed) < 10 { stop() }
    }

    private func stop() {
        speed = 0
        scroll = { _ in false }
        animation?.end()
        animation = nil
    }
}
