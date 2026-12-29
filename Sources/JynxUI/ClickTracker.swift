import Jynx

/// Turns pointer events into clicks: the primary button pressed inside some bounds and
/// released inside them. For a control that has the keyboard, so are Enter, and Space when
/// released. A value a control holds and feeds its events to.
public struct ClickTracker: Equatable, Sendable {
    private var isDown = false
    private var isOver = false
    private var isSpaceDown = false
    private var isEnterDown = false

    public init() {}

    /// Whether releasing the button now would be a click: it is held, with the pointer inside.
    /// The same for Space.
    public var isPressed: Bool { isDown && isOver || isSpaceDown }

    /// Whether the pointer is inside.
    public var isHovered: Bool { isOver }

    /// Whether `event` is one this follows, which a control should then say it used.
    public static func uses(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown, .pointerMove, .pointerUp, .keyDown(.space), .keyUp(.space),
             .keyDown(.enter), .keyUp(.enter), .keyDown(.numpadEnter), .keyUp(.numpadEnter): true
        default: false
        }
    }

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
            let clicked = isDown && isOver
            isDown = false
            return clicked
        case .pointerExit:  // while pressed, this means the press was cancelled
            isDown = false
            isOver = false
        case .keyDown(.space):
            isSpaceDown = true
        case .keyUp(.space):
            defer { isSpaceDown = false }
            return isSpaceDown
        case .keyDown(.enter), .keyDown(.numpadEnter):  // comes again and again while it is held
            defer { isEnterDown = true }
            return !isEnterDown
        case .keyUp(.enter), .keyUp(.numpadEnter):
            isEnterDown = false
        case .focusLost:
            isSpaceDown = false
            isEnterDown = false
        default:
            break
        }
        return false
    }
}
