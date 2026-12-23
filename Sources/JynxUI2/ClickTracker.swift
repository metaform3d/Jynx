import Jynx

/// Turns pointer events into clicks: the primary button pressed inside some bounds and
/// released inside them. A value a control holds and feeds its events to.
public struct ClickTracker: Equatable, Sendable {
    private var isDown = false
    private var isOver = false

    public init() {}

    /// Whether releasing the button now would be a click: it is held, with the pointer inside.
    public var isPressed: Bool { isDown && isOver }

    /// Follows `event`, in the same coordinates as `bounds`. Returns true if it completes a click.
    public mutating func handle(_ event: InputEvent, in bounds: Rect) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary:
            isDown = true
            isOver = bounds.contains(x: p.x, y: p.y)
        case .pointerMove(let p):
            isOver = bounds.contains(x: p.x, y: p.y)
        case .pointerUp(let p) where p.button == .primary:
            isOver = bounds.contains(x: p.x, y: p.y)
            let clicked = isPressed
            isDown = false
            return clicked
        case .pointerExit:  // while pressed, this means the press was cancelled
            isDown = false
            isOver = false
        default:
            break
        }
        return false
    }
}
