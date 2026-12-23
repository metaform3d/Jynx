import Jynx
import Observation
import Synchronization

/// A layer that a layout can place.
@MainActor
public protocol PlaceableLayer: Layer {
    /// Set by the layout. The layer's coordinates are points from its top-left corner.
    var placement: LayerPlacement { get set }
    /// Called after each layout with the layer's exact size, and where its element's children
    /// are (those shown), in the layer's coordinates. A control that arranges parts with a layout (labels on
    /// buttons, say) draws its own graphics to match. The default does nothing.
    func placed(size: Size, children: [Rect])
}

extension PlaceableLayer {
    public func placed(size: Size, children: [Rect]) {}
}

/// A UI for a model, made from a `UIElement` description: `Layout(model, .vStack([...]))`.
/// Show it in an app with `show(in:)`, or put it in another layout with `.layout(_:)`.
///
/// The tree, and each element's layer, are made once. Laying out again only moves the layers,
/// so they keep their state. There are two reasons to lay out again: the space changes, or a
/// model value that affects sizes does (`.text(\.title)`, `.show(\.hasTasks)`). Values that only controls
/// read (`.toggle(\.isOn)`, `.enable(\.canFinish)`) redraw them, with no layout.
@MainActor
public final class Layout<Model: AnyObject & Observable> {
    public let model: Model
    let element: UIElement<Model>
    let root: Junction
    /// The UI's layers, once shown.
    private var layers: [any Layer]?
    private var last: (rect: Rect, scale: Double, fits: Bool)?
    /// A value that affects sizes changed since the last layout.
    private let modelChanged = Flag()

    /// How many layouts have run (for tests and debugging).
    private(set) var layoutCount = 0
    private weak var context: AppContext?

    private let theme: @MainActor () -> Theme

    /// Inside another layout, that one's theme is used instead of `theme`.
    public convenience init(_ model: Model, theme: Theme = .light, _ element: UIElement<Model>) {
        self.init(model: model, theme: { theme }, element)
    }

    /// A UI whose theme is in the model, so it can change.
    public convenience init(_ model: Model, theme: KeyPath<Model, Theme>, _ element: UIElement<Model>) {
        self.init(model: model, theme: { model[keyPath: theme] }, element)
    }

    private init(model: Model, theme: @escaping @MainActor () -> Theme, _ element: UIElement<Model>) {
        self.model = model
        self.theme = theme
        self.element = element
        root = Junction(element, model: { model })
    }

    /// Adds the UI's layers to `context`, making them the first time.
    public func show(in context: AppContext) {
        self.context = context
        let layers = self.layers ?? root.makeLayers(in: Surroundings(app: context, theme: theme))
        self.layers = layers
        layers.forEach(context.addLayer)
        last = nil  // new layers haven't been placed
    }

    /// Lays out the UI in `rect` (points) and moves its layers there. `scale` is pixels per
    /// point. Returns false if the content needs more space than that, and so runs past the edge.
    /// Does nothing if there is no reason to lay out again, so it can be called every frame.
    @discardableResult
    public func arrange(in rect: Rect, scale: Double = 1) -> Bool {
        if let last, last.rect == rect, last.scale == scale, !modelChanged.isSet { return last.fits }
        layoutCount += 1
        modelChanged.isSet = false
        readModel()
        let width = root.measureWidth()
        root.placeX(Segment(start: rect.x, length: rect.width))
        let height = root.measureHeight()
        root.placeY(Segment(start: rect.y, length: rect.height))
        root.placeLayers(origin: (0, 0), scale: scale)
        let fits = width.min <= rect.width && height.min <= rect.height
        last = (rect, scale, fits)
        return fits
    }

    /// Reads the values that affect sizes. When one changes, the next `arrange` lays
    /// out again, and a frame is requested so that there is one.
    private func readModel() {
        withObservationTracking {
            root.readModel()
        } onChange: { [weak self, modelChanged] in
            modelChanged.isSet = true  // at once: a frame may be drawn before the task runs
            Task { @MainActor in self?.context?.frames.requestFrame() }
        }
    }
}

/// A Bool that can be set from any thread, as observation's `onChange` may be.
private final class Flag: Sendable {
    private let value = Atomic(false)
    var isSet: Bool {
        get { value.load(ordering: .acquiring) }
        set { value.store(newValue, ordering: .releasing) }
    }
}
