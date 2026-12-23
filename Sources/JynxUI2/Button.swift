import Jynx
import Observation

/// How a button looks. Conform to it for a different graphical style.
@MainActor
public protocol ButtonLook {
    /// Space between the title and the button's edges.
    var padding: EdgeInsets { get }
    var titleColor: Color { get }
    /// Draws the button filling `bounds`. Its title goes on top.
    func draw(isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas)
}

/// A rounded rectangle in one colour.
public struct FilledButtonLook: ButtonLook {
    public var color: Color
    public var titleColor = Color.white
    public var padding = EdgeInsets(horizontal: 14, vertical: 7)
    public var cornerRadius = 6.0

    public init(color: Color = Color(hex: 0x3478F6)) { self.color = color }

    public func draw(isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas) {
        canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height, radius: cornerRadius,
                               color: color.mixed(with: .black, isPressed ? 0.2 : 0).opacity(isEnabled ? 1 : 0.4))
    }
}

/// A layer that runs an action when clicked.
@Observable @MainActor
public final class ButtonLayer: PlaceableLayer {
    public var placement = LayerPlacement.fill
    private var click = ClickTracker()
    @ObservationIgnored private let look: any ButtonLook
    @ObservationIgnored private let isEnabled: @MainActor () -> Bool
    @ObservationIgnored private let action: @MainActor () -> Void
    @ObservationIgnored private let canvas: Canvas

    public init(context: AppContext, look: any ButtonLook, isEnabled: @escaping @MainActor () -> Bool = { true },
                action: @escaping @MainActor () -> Void) {
        canvas = Canvas(gpu: context.gpu)
        self.look = look
        self.isEnabled = isEnabled
        self.action = action
    }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        if click.handle(event, in: geometry.bounds) { action() }
        switch event {
        case .pointerDown, .pointerMove, .pointerUp: return true
        default: return false
        }
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.draw(frame, in: geometry) { bounds in
            look.draw(isPressed: click.isPressed, isEnabled: isEnabled(), in: bounds, on: canvas)
        }
    }
}

extension UIElement {
    /// A button. The action gets the model: `.button("Clear") { $0.clear() }`.
    public static func button(_ title: String, look: any ButtonLook = FilledButtonLook(),
                              action: @escaping @MainActor (Model) -> Void) -> UIElement {
        button(.text(title, color: look.titleColor), look, action)
    }

    /// A button with its title from the model.
    public static func button(_ title: KeyPath<Model, String>, look: any ButtonLook = FilledButtonLook(),
                              action: @escaping @MainActor (Model) -> Void) -> UIElement {
        button(.text(title, color: look.titleColor), look, action)
    }

    private static func button(_ title: UIElement, _ look: any ButtonLook, _ action: @escaping @MainActor (Model) -> Void) -> UIElement {
        UIElement(Border(look.padding), [title]) { context in
            ButtonLayer(context: context.app, look: look, isEnabled: context.isEnabled) { action(context.model) }
        }
    }
}
