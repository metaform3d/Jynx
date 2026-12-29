/// Input delivered to an app, a layer or a UI node. Positions are in the receiver's own
/// coordinates: origin at its top left, in drawable pixels for apps and layers (matching
/// `GPUFrame.width` / `height`) and in points for UI nodes. Whoever passes an event on
/// moves it into the receiver's coordinates, so nothing needs to know where it sits in the window.
public enum InputEvent: Sendable {
    case pointerDown(PointerEvent)
    case pointerUp(PointerEvent)
    /// The pointer moved. `button` is `.primary` while the primary button is held.
    case pointerMove(PointerEvent)
    /// The pointer came over the receiver (or over the part of it not covered by something
    /// in front). A `pointerMove` at the same position follows.
    case pointerEnter(PointerEvent)
    /// The pointer left the receiver, or is now over something in front of it.
    case pointerExit
    /// A key went down, or is being held: then it comes again and again, with `isRepeat` true.
    /// Repeats go to whoever has the keyboard now, who may not have had the first.
    case keyDown(Key, isRepeat: Bool = false)
    case keyUp(Key)
    /// Typed text (after keyboard layout and dead keys), separate from `keyDown`.
    case text(String)
    /// Cut, copy or paste, from the platform's shortcut (Ctrl or Cmd with X, C or V). The
    /// key's own `keyDown` comes first.
    case edit(EditCommand)
    /// Mouse wheel or touchpad scrolling at a position.
    case scroll(ScrollEvent)
    /// The receiver now gets keyboard input.
    case focusGained
    /// The receiver no longer gets keyboard input (another part of the window was clicked,
    /// or the window lost focus). Keys held now may never send `keyUp`: forget them here.
    case focusLost

    /// The pointer position, for events that have one.
    public var position: (x: Double, y: Double)? {
        switch self {
        case .pointerDown(let p), .pointerUp(let p), .pointerMove(let p), .pointerEnter(let p): return (p.x, p.y)
        case .scroll(let s): return (s.x, s.y)
        default: return nil
        }
    }

    /// The same event in coordinates offset by (`x`, `y`) and then multiplied by `scale`:
    /// a position p becomes (p - origin) * scale. Scroll distances are scaled too.
    public func converted(originX x: Double, originY y: Double, scale: Double = 1) -> InputEvent {
        mapped(point: { (($0 - x) * scale, ($1 - y) * scale) }, distance: { ($0 * scale, $1 * scale) })
    }

    /// The same event with its position and scroll distance, if it has them, changed by these.
    package func mapped(point: (Double, Double) -> (x: Double, y: Double),
                        distance: (Double, Double) -> (x: Double, y: Double)) -> InputEvent {
        func map(_ p: PointerEvent) -> PointerEvent {
            let to = point(p.x, p.y)
            return PointerEvent(x: to.x, y: to.y, button: p.button, isTouch: p.isTouch)
        }
        switch self {
        case .pointerDown(let p): return .pointerDown(map(p))
        case .pointerUp(let p): return .pointerUp(map(p))
        case .pointerMove(let p): return .pointerMove(map(p))
        case .pointerEnter(let p): return .pointerEnter(map(p))
        case .scroll(let s):
            let to = point(s.x, s.y), by = distance(s.dx, s.dy)
            return .scroll(ScrollEvent(x: to.x, y: to.y, dx: by.x, dy: by.y))
        default: return self
        }
    }
}

/// What to do with the clipboard and the receiver's selection.
public enum EditCommand: Sendable, Equatable {
    /// Put the selection on the clipboard (`Clipboard.write`) and delete it.
    case cut
    /// Put the selection on the clipboard (`Clipboard.write`).
    case copy
    /// Replace the selection with this text, from the clipboard. It may have line breaks.
    case paste(String)
}

/// Scrolling. Positive `dy` means "move towards the end": scroll down.
public struct ScrollEvent: Sendable {
    /// Pointer position.
    public var x: Double
    public var y: Double
    /// How far to scroll the content.
    public var dx: Double
    public var dy: Double

    public init(x: Double, y: Double, dx: Double, dy: Double) {
        self.x = x; self.y = y; self.dx = dx; self.dy = dy
    }
}

public struct PointerEvent: Sendable {
    public var x: Double
    public var y: Double
    public var button: PointerButton
    /// From a finger, not a mouse, touchpad or pen. Only the first finger down is a pointer.
    public var isTouch: Bool

    public init(x: Double, y: Double, button: PointerButton, isTouch: Bool = false) {
        self.x = x; self.y = y; self.button = button; self.isTouch = isTouch
    }
}

public enum PointerButton: Sendable, Hashable {
    case none, primary, secondary, middle
    case other(Int)
}

/// A physical key, named like the browser's `KeyboardEvent.code` ("KeyA", "Space", "ArrowLeft").
/// It identifies the key's position, not the character typed: typed text arrives as `InputEvent.text`.
public struct Key: Hashable, Sendable, CustomStringConvertible {
    public let code: String
    public init(code: String) { self.code = code }
    public var description: String { code }

    public static let space = Key(code: "Space")
    public static let enter = Key(code: "Enter")
    /// The numpad's Enter. JynxUI's controls treat it like `enter`.
    public static let numpadEnter = Key(code: "NumpadEnter")
    public static let escape = Key(code: "Escape")
    public static let tab = Key(code: "Tab")
    public static let backspace = Key(code: "Backspace")
    public static let delete = Key(code: "Delete")
    public static let home = Key(code: "Home")
    public static let end = Key(code: "End")
    public static let shiftLeft = Key(code: "ShiftLeft")
    public static let shiftRight = Key(code: "ShiftRight")
    public static let arrowLeft = Key(code: "ArrowLeft")
    public static let arrowRight = Key(code: "ArrowRight")
    public static let arrowUp = Key(code: "ArrowUp")
    public static let arrowDown = Key(code: "ArrowDown")

    /// "A"..."Z" -> "KeyA"..."KeyZ".
    public static func letter(_ letter: Character) -> Key { Key(code: "Key\(letter.uppercased())") }
    /// 0...9 -> "Digit0"..."Digit9".
    public static func digit(_ digit: Int) -> Key { Key(code: "Digit\(digit)") }
    /// 0...9 -> "Numpad0"..."Numpad9", whether or not Num Lock is on. With it on, the digit
    /// also arrives as `InputEvent.text`.
    public static func numpad(_ digit: Int) -> Key { Key(code: "Numpad\(digit)") }
}
