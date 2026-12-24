import Jynx
import Observation

// How controls look. Each kind of control has a protocol, and its layer draws with anything that
// conforms to it.

/// How a button looks. Conform to it for a different graphical style.
@MainActor
public protocol ButtonLook {
    /// Space between the title and the button's edges.
    var padding: EdgeInsets { get }
    var titleColor: KeyPath<Theme, Color> { get }
    /// Draws the button filling `bounds`. Its title goes on top.
    func draw(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

/// A button drawn by hand, in place of a title and a `ButtonLook`. It can show anything in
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
    var size: Size { get }
    /// Draws the control filling `bounds`.
    func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

/// How the parts of a list around its rows look. Conform to it for a different graphical style.
@MainActor
public protocol ListLook {
    /// Width of the space for the grips, left of the rows.
    var gripWidth: Double { get }
    /// Width of the space for the delete marks, right of the rows.
    var deleteWidth: Double { get }
    func drawGrip(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
    func drawDelete(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}
