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
///         func draw(_ model: Year, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) { ... model.color(day) ... }
///     }
///     ... .button(DayFace(day: 5)) { $0.mark(5) }.tag(.day)
@MainActor
public protocol ButtonFace<Model> {
    associatedtype Model: AnyObject & Observable
    // What it needs. The default is zero: the size comes from the style sheet, by the button's tags.
    var width: Extent { get }
    var height: Extent { get }
    /// Draws the button filling `bounds`.
    func draw(_ model: Model, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

extension ButtonFace {
    public var width: Extent { Extent(min: 0) }
    public var height: Extent { Extent(min: 0) }
}

/// How a boolean control looks. Conform to it for a different graphical style.
@MainActor
public protocol BooleanLook {
    /// The control's kind for the style sheet. The default is `.toggle`.
    var kind: StyleTag { get }
    /// It is at least this large. The default is zero: the size comes from the style sheet.
    var size: Size { get }
    /// Draws the control filling `bounds`. When on, `state.style` has the state `.on`.
    func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

extension BooleanLook {
    public var kind: StyleTag { .toggle }
    public var size: Size { .zero }
}

/// How the marks beside a list's rows look. Conform to it for a different graphical style. The
/// space for them, and their colours, are in the style's `ListStyle`.
@MainActor
public protocol ListLook {
    func drawGrip(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
    func drawDelete(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
    /// While a row is dragged, over the rows: marks it, and where it goes if it is let go now. `y` is
    /// between two rows, or nil if it stays where it is. The default tints the row and draws a line.
    func drawDrag(_ state: ControlState, of row: Rect, to y: Double?, in bounds: Rect, on canvas: SharedCanvas)
}

extension ListLook {
    public func drawDrag(_ state: ControlState, of row: Rect, to y: Double?, in bounds: Rect, on canvas: SharedCanvas) {
        let style = state.style[ListStyle.self], line = style.dropLine
        canvas.fillRoundedRect(x: row.x, y: row.y, width: row.width, height: row.height, radius: style.draggedRadius, color: style.draggedRow)
        guard let y else { return }
        let top = min(max(y - line.width / 2, bounds.y), bounds.maxY - line.width)
        canvas.fillRoundedRect(x: bounds.x, y: top, width: bounds.width, height: line.width, radius: line.width / 2, color: line.color)
    }
}
