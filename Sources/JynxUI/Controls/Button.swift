import Jynx
import Observation

/// A layer that runs an action when clicked, or with Space or Enter.
@Observable @MainActor
public final class ButtonLayer<Model: AnyObject & Observable>: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement: any LayerPlacement = FillPlacement()
    private var click = ClickTracker()
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let drawFace: (@MainActor (Model, ControlState, Rect, SharedCanvas) -> Void)?
    @ObservationIgnored private let action: @MainActor (Model) -> Void

    /// Draws the box of its element's style.
    public convenience init(_ context: LayerContext<Model>, action: @escaping @MainActor (Model) -> Void) {
        self.init(context, draw: nil, action: action)
    }

    public convenience init(_ context: LayerContext<Model>, face: any ButtonFace<Model>, action: @escaping @MainActor (Model) -> Void) {
        self.init(context, draw: { face.draw($0, $1, in: $2, on: $3) }, action: action)
    }

    init(_ context: LayerContext<Model>, draw: (@MainActor (Model, ControlState, Rect, SharedCanvas) -> Void)?,
                 action: @escaping @MainActor (Model) -> Void) {
        self.context = context
        drawFace = draw
        self.action = action
    }

    public var acceptsFocus: Bool { true }

    public var states: [StyleTag] { click.states }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        if click.handle(event, in: geometry.bounds) { action(context.model) }
        return ClickTracker.uses(event)
    }

    public func draw(_ target: SharedDrawContext) {
        if let drawFace {
            drawFace(context.model, context.state(states), target.bounds, target.canvas)
        } else {
            target.canvas.drawBox(context.style(states), in: target.bounds)
        }
    }
}

extension UIElement {
    /// A button. The action gets the model: `.button("Clear") { $0.clear() }`. How it looks is up to
    /// the style sheet: `.button("Cancel", .secondary) { ... }`.
    public static func button(_ title: String, _ tags: StyleTag..., action: @escaping @MainActor (Model) -> Void) -> UIElement {
        button(.text(title), tags) { ButtonLayer($0, action: action) }
    }

    /// A button with its title from the model.
    public static func button(_ title: KeyPath<Model, String>, _ tags: StyleTag..., action: @escaping @MainActor (Model) -> Void) -> UIElement {
        button(.text(title), tags) { ButtonLayer($0, action: action) }
    }

    /// A button drawn by hand. It has no tags to start with; those it is given are for the face to use.
    public static func button(_ face: some ButtonFace<Model>, action: @escaping @MainActor (Model) -> Void) -> UIElement {
        var element = UIElement(Box(width: face.width, height: face.height)) { ButtonLayer($0, face: face, action: action) }
        element.takesTags = true
        return element
    }

    static func button(_ title: UIElement, _ tags: [StyleTag], layer: @escaping MakeLayer) -> UIElement {
        UIElement(.button, Centered(), [title], layer: layer).tagged(tags.map { ($0, nil) })
    }
}
