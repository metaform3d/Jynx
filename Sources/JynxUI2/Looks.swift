import Jynx
import Observation

// How controls look. Each kind of control has a protocol, and its layer draws with anything that
// conforms to it.

/// A button drawn by hand, in place of a title in the box its style describes. It can show anything in
/// the model: when something `@Observable` that it read changes, the button is drawn again.
/// Until then its drawing is kept, so it mustn't depend on anything else that changes.
///
///     struct DayFace: ButtonFace {
///         let day: Int
///         var width: Extent { Extent(min: 30) }
///         var height: Extent { Extent(min: 30) }
///         func draw(_ model: Year, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) { ... model.color(day) ... }
///     }
///     ... .button(DayFace(day: 5)) { $0.mark(5) }
@MainActor
public protocol ButtonFace<Model> {
    associatedtype Model: AnyObject & Observable
    var width: Extent { get }
    var height: Extent { get }
    /// Draws the button filling `bounds`.
    func draw(_ model: Model, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

/// How a boolean control looks. Conform to it for a different graphical style.
@MainActor
public protocol BooleanLook {
    /// The control's kind for the style sheet. The default is one that sheets don't change.
    var kind: StyleTag { get }
    /// It is at least this large. The default is zero: the size comes from the style sheet.
    var size: Size { get }
    /// Draws the control filling `bounds`. When on, `state.style` has the state `.on`.
    func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

extension BooleanLook {
    public var kind: StyleTag { StyleTag("toggle") }
    public var size: Size { .zero }
}

/// How the marks beside a list's rows look. Conform to it for a different graphical style. The
/// space for them, and their colours, are in the style's `ListStyle`.
@MainActor
public protocol ListLook {
    func drawGrip(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
    func drawDelete(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}
