import Jynx
import Observation

/// How a button looks. Conform to it for a different graphical style.
@MainActor
public protocol ButtonLook {
    /// Space between the title and the button's edges.
    var padding: EdgeInsets { get }
    var titleColor: KeyPath<Theme, Color> { get }
    /// Draws the button filling `bounds`. Its title goes on top.
    func draw(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

/// A rounded rectangle in one colour.
public struct FilledButtonLook: ButtonLook {
    public var color: KeyPath<Theme, Color>
    public var titleColor: KeyPath<Theme, Color>
    public var padding = EdgeInsets(horizontal: 14, vertical: 7)

    public init(color: KeyPath<Theme, Color> = \.accent, titleColor: KeyPath<Theme, Color> = \.onAccent) {
        self.color = color
        self.titleColor = titleColor
    }

    /// For actions that matter less: a neutral fill.
    public static var secondary: FilledButtonLook { FilledButtonLook(color: \.control, titleColor: \.text) }

    public func draw(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height,
                               radius: state.theme.cornerRadius, color: state.shaded(state.theme[keyPath: color]))
    }
}

extension ButtonLook where Self == FilledButtonLook {
    public static var filled: FilledButtonLook { FilledButtonLook() }
    public static var secondary: FilledButtonLook { FilledButtonLook.secondary }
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

/// A layer that runs an action when clicked, or with Space or Enter.
@Observable @MainActor
public final class ButtonLayer<Model: AnyObject & Observable>: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement = LayerPlacement.fill
    private var click = ClickTracker()
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let drawFace: @MainActor (Model, ControlState, Rect, SharedCanvas) -> Void
    @ObservationIgnored private let action: @MainActor (Model) -> Void

    public convenience init(_ context: LayerContext<Model>, look: any ButtonLook, action: @escaping @MainActor (Model) -> Void) {
        self.init(context, draw: { look.draw($1, in: $2, on: $3) }, action: action)
    }

    public convenience init(_ context: LayerContext<Model>, face: any ButtonFace<Model>, action: @escaping @MainActor (Model) -> Void) {
        self.init(context, draw: { face.draw($0, $1, in: $2, on: $3) }, action: action)
    }

    private init(_ context: LayerContext<Model>, draw: @escaping @MainActor (Model, ControlState, Rect, SharedCanvas) -> Void,
                 action: @escaping @MainActor (Model) -> Void) {
        self.context = context
        drawFace = draw
        self.action = action
    }

    public var acceptsFocus: Bool { true }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        if click.handle(event, in: geometry.bounds) { action(context.model) }
        return ClickTracker.uses(event)
    }

    public func draw(_ target: SharedDrawContext) {
        drawFace(context.model, context.state(click), target.bounds, target.canvas)
    }
}

extension UIElement {
    /// A button. The action gets the model: `.button("Clear") { $0.clear() }`.
    public static func button(_ title: String, look: any ButtonLook = .filled,
                              action: @escaping @MainActor (Model) -> Void) -> UIElement {
        button(.text(title, color: look.titleColor), look, action)
    }

    /// A button with its title from the model.
    public static func button(_ title: KeyPath<Model, String>, look: any ButtonLook = .filled,
                              action: @escaping @MainActor (Model) -> Void) -> UIElement {
        button(.text(title, color: look.titleColor), look, action)
    }

    /// A button drawn by hand.
    public static func button(_ face: some ButtonFace<Model>, action: @escaping @MainActor (Model) -> Void) -> UIElement {
        UIElement(Box(width: face.width, height: face.height)) { ButtonLayer($0, face: face, action: action) }
    }

    private static func button(_ title: UIElement, _ look: any ButtonLook, _ action: @escaping @MainActor (Model) -> Void) -> UIElement {
        UIElement(Border(look.padding), [title]) { ButtonLayer($0, look: look, action: action) }
    }
}
