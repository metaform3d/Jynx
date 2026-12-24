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
    /// Whether it is for editing text. Then a click gives it the keyboard, and it shows by
    /// itself that it has it, instead of getting a ring. (Whether a layer can have the keyboard
    /// at all is `acceptsFocus`.) The default is false.
    var isTextInput: Bool { get }
}

extension PlaceableLayer {
    public var isTextInput: Bool { false }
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
    let focus = KeyboardFocus()
    /// The whole UI as a layer, once shown.
    private var layer: LayoutLayer?
    private var last: (rect: Rect, scale: Double, minShrink: Double, fits: Bool)?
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
        focus.findControls = { [weak root] in root?.hosts ?? [] }
    }

    /// Adds the UI to `context`, making its layers the first time.
    public func show(in context: AppContext) {
        context.addLayer(layer(in: context))
    }

    func layer(in context: AppContext) -> LayoutLayer {
        if let layer { return layer }
        self.context = context
        let ring = context.canvas
        focus.drawRing = { [theme] frame, geometry in
            ring.draw(frame, in: geometry) { bounds in
                let theme = theme()
                ring.strokeRoundedRect(x: bounds.x - 1, y: bounds.y - 1, width: bounds.width + 2, height: bounds.height + 2,
                                       radius: theme.cornerRadius + 1, color: theme.focusRing, lineWidth: 2)
            }
        }
        let layer = LayoutLayer(context, root.makeLayers(in: Surroundings(app: context, theme: theme, focus: focus)), focus: focus)
        self.layer = layer
        last = nil  // new layers haven't been placed
        return layer
    }

    /// Lays out the UI in the app's whole area. See `arrange(in:scale:shrinkingTo:)`.
    @discardableResult
    public func arrange(filling context: AppContext, shrinkingTo minShrink: Double = 1) -> Bool {
        let scale = context.displayScale
        return arrange(in: Rect(x: 0, y: 0, width: Double(context.width) / scale, height: Double(context.height) / scale),
                       scale: scale, shrinkingTo: minShrink)
    }

    /// Lays out the UI in `rect` (points) and moves its layers there. `scale` is pixels per
    /// point. If the content doesn't fit, everything is drawn smaller, down to `minShrink` times
    /// its size (1: never). Returns false if it still doesn't fit, and so runs past the edge.
    /// Does nothing if there is no reason to lay out again, so it can be called every frame.
    @discardableResult
    public func arrange(in rect: Rect, scale: Double = 1, shrinkingTo minShrink: Double = 1) -> Bool {
        defer { focus.layoutChanged() }
        if let last, last.rect == rect, last.scale == scale, last.minShrink == minShrink, !modelChanged.isSet { return last.fits }
        layoutCount += 1
        modelChanged.isSet = false
        readModel()
        var shrink = 1.0, fits = settle(in: rect, shrink)
        if !fits, minShrink > 0, minShrink < 1 {
            shrink = minShrink
            fits = settle(in: rect, shrink)
            if fits {
                // It fits at `shrink`, not at `tooBig`. Text wraps, so there is no computing
                // the largest that fits from one try.
                var tooBig = 1.0
                while tooBig - shrink > 0.002 {
                    let middle = (shrink + tooBig) / 2
                    if settle(in: rect, middle) { shrink = middle } else { tooBig = middle }
                }
                _ = settle(in: rect, shrink)
            }
        }
        root.placeLayers(origin: (0, 0), scale: scale * shrink)
        last = (rect, scale, minShrink, fits)
        return fits
    }

    /// Works out where everything goes in `rect`, with everything `shrink` times its size.
    /// Returns whether it fits.
    private func settle(in rect: Rect, _ shrink: Double) -> Bool {
        let space = Rect(x: rect.x / shrink, y: rect.y / shrink, width: rect.width / shrink, height: rect.height / shrink)
        let width = root.measureWidth()
        root.placeX(Segment(start: space.x, length: space.width))
        let height = root.measureHeight()
        root.placeY(Segment(start: space.y, length: space.height))
        return width.min <= space.width && height.min <= space.height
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
