import Jynx
import Observation

/// How a boolean control looks. Conform to it for a different graphical style.
@MainActor
public protocol BooleanLook {
    var size: Size { get }
    /// Draws the control filling `bounds`.
    func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas)
}

/// A layer that shows a Bool and flips it when clicked.
///
/// It works alone: it has no parent to tell and never causes a layout. It redraws when
/// something it read while drawing changes: the bound value, its press state, its placement,
/// or the theme.
@Observable @MainActor
public final class BooleanControl<Model: AnyObject & Observable>: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement = LayerPlacement.fill
    private var click = ClickTracker()

    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let value: Binding<Bool>
    @ObservationIgnored private let look: any BooleanLook

    public init(_ context: LayerContext<Model>, _ value: Binding<Bool>, look: any BooleanLook) {
        self.context = context
        self.value = value
        self.look = look
    }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        if click.handle(event, in: geometry.bounds) { value.set(!value.get()) }
        return ClickTracker.uses(event)
    }

    public var acceptsFocus: Bool { true }

    public func draw(_ target: SharedDrawContext) {
        look.draw(isOn: value.get(), context.state(click), in: target.bounds, on: target.canvas)
    }
}

extension UIElement {
    /// A checkbox, or another `look`, for a Bool.
    public static func toggle(_ value: ReferenceWritableKeyPath<Model, Bool>, look: any BooleanLook = CheckboxLook()) -> UIElement {
        UIElement(Box(width: Extent(min: look.size.width), height: Extent(min: look.size.height))) { context in
            BooleanControl(context, context.binding(value), look: look)
        }
    }
}
