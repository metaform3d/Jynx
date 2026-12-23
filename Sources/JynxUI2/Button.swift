import Jynx
import Observation

/// How a button looks. Conform to it for a different graphical style.
@MainActor
public protocol ButtonLook {
    /// Space between the title and the button's edges.
    var padding: EdgeInsets { get }
    var titleColor: KeyPath<Theme, Color> { get }
    /// Draws the button filling `bounds`. Its title goes on top.
    func draw(_ state: ControlState, in bounds: Rect, on canvas: Canvas)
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

    public func draw(_ state: ControlState, in bounds: Rect, on canvas: Canvas) {
        canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height,
                               radius: state.theme.cornerRadius, color: state.shaded(state.theme[keyPath: color]))
    }
}

extension ButtonLook where Self == FilledButtonLook {
    public static var filled: FilledButtonLook { FilledButtonLook() }
    public static var secondary: FilledButtonLook { FilledButtonLook.secondary }
}

/// A layer that runs an action when clicked.
@Observable @MainActor
public final class ButtonLayer<Model: AnyObject & Observable>: PlaceableLayer {
    public var placement = LayerPlacement.fill
    private var click = ClickTracker()
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let look: any ButtonLook
    @ObservationIgnored private let action: @MainActor (Model) -> Void
    @ObservationIgnored private let canvas: Canvas

    public init(_ context: LayerContext<Model>, look: any ButtonLook, action: @escaping @MainActor (Model) -> Void) {
        self.context = context
        self.look = look
        self.action = action
        canvas = Canvas(gpu: context.app.gpu)
    }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        if click.handle(event, in: geometry.bounds) { action(context.model) }
        switch event {
        case .pointerDown, .pointerMove, .pointerUp: return true
        default: return false
        }
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.draw(frame, in: geometry) { bounds in
            look.draw(context.state(isPressed: click.isPressed), in: bounds, on: canvas)
        }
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

    private static func button(_ title: UIElement, _ look: any ButtonLook, _ action: @escaping @MainActor (Model) -> Void) -> UIElement {
        UIElement(Border(look.padding), [title]) { ButtonLayer($0, look: look, action: action) }
    }
}
