import Jynx
import Observation

/// A layer that shows a Bool and flips it when clicked.
///
/// It works alone: it has no parent to tell and never causes a layout. It redraws when
/// something it read while drawing changes: the bound value, its press state, its placement,
/// or its style.
@Observable @MainActor
public final class BooleanControl<Model: AnyObject & Observable>: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement: any LayerPlacement = FillPlacement()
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
    public var states: [StyleTag] { (value.get() ? [.on] : []) + click.states }

    public func draw(_ target: SharedDrawContext) {
        look.draw(isOn: value.get(), context.state(states), in: target.bounds, on: target.canvas)
    }
}

extension UIElement {
    /// A checkbox, or another `look`, for a Bool: `.toggle(\.isDark, look: .switch)`.
    public static func toggle(_ value: ReferenceWritableKeyPath<Model, Bool>, look: any BooleanLook = .checkbox) -> UIElement {
        UIElement(look.kind, Box(width: Extent(min: look.size.width), height: Extent(min: look.size.height))) { context in
            BooleanControl(context, context.binding(value), look: look)
        }
    }
}
