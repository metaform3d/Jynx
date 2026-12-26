import Jynx
import Observation

/// A UI for a model, made from a `UIElement` description: `Layout(model, .vStack([...]))`.
/// Show it in an app with `show(in:)`, or put it in another layout with `.layout(_:)`.
///
/// The tree, and each element's layer, are made once. Laying out again only moves the layers,
/// so they keep their state. There are two reasons to lay out again: the space changes, or a
/// model value that affects sizes does (`.text(\.title)`, `.show(\.hasTasks)`, the style sheet).
/// Only the elements that this changes, and those around them, are measured again. If it was only
/// a colour, nothing is. Values that only controls read (`.toggle(\.isOn)`, `.enable(\.canFinish)`)
/// redraw them, with no layout.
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
    private let modelChanged = AtomicFlag()

    /// How many layouts have run (for tests and debugging).
    private(set) var layoutCount = 0
    private weak var context: AppContext?

    private let sheet: @MainActor () -> StyleSheet

    /// What the elements' tags look like is in `style`. Inside another layout, that one's is
    /// used instead.
    public convenience init(_ model: Model, style: StyleSheet, _ element: UIElement<Model>) {
        self.init(model: model, sheet: { style }, element)
    }

    /// A UI whose style sheet is in the model, so it can change.
    public convenience init(_ model: Model, style: KeyPath<Model, StyleSheet>, _ element: UIElement<Model>) {
        self.init(model: model, sheet: { model[keyPath: style] }, element)
    }

    /// A UI that uses no tags.
    public convenience init(_ model: Model, theme: Theme = .light, _ element: UIElement<Model>) {
        self.init(model, style: StyleSheet(theme), element)
    }

    /// The same with the theme in the model, so it can change.
    public convenience init(_ model: Model, theme: KeyPath<Model, Theme>, _ element: UIElement<Model>) {
        self.init(model: model, sheet: { StyleSheet(model[keyPath: theme]) }, element)
    }

    private init(model: Model, sheet: @escaping @MainActor () -> StyleSheet, _ element: UIElement<Model>) {
        self.model = model
        self.sheet = {
            var sheet = sheet()
            sheet.isForTouch = sheet.isForTouch ?? OnScreenKeyboard.isLikely
            return sheet
        }
        self.element = element
        root = Junction(element, model: { model })
        focus.findControls = { [weak root] in root?.hosts ?? [] }
        focus.reveal = { [weak root] in root?.reveal($0) }
        focus.passOn = { [weak root] in root?.passOn($0, from: $1) }
    }

    /// Adds the UI to `context`, making its layers the first time.
    public func show(in context: AppContext) {
        context.addLayer(layer(in: context))
    }

    /// The UI as a layer, to put somewhere else than straight in an app: in a `GroupLayer`, say.
    /// It covers what it is in, and `arrange` places the UI from the corner of that. Always the same one.
    public func layer(in context: AppContext) -> any Layer { liveLayer(in: context) }

    func liveLayer(in context: AppContext) -> LayoutLayer {
        if let layer { return layer }
        self.context = context
        focus.isEmbedded = context.frames.parent != nil
        focus.drawRing = { [sheet] target in
            let bounds = target.bounds, style = sheet().style([.focusRing]), line = style.outline?.width ?? 0
            target.canvas.drawBox(style, in: Rect(x: bounds.x - line, y: bounds.y - line, width: bounds.width + 2 * line, height: bounds.height + 2 * line))
        }
        let layer = LayoutLayer(context, root.makeLayers(in: Surroundings(app: context, sheet: sheet, focus: focus)), focus: focus)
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
        var isChanged = false
        if last == nil || modelChanged.isSet {
            modelChanged.isSet = false
            isChanged = readModel()
        }
        if let last, last.rect == rect, last.scale == scale, last.minShrink == minShrink, !isChanged { return last.fits }
        layoutCount += 1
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
                // With text wrapped as it is now, this is the largest exactly. Without it, the size
                // would go up in steps while a window is resized.
                let exact = min(rect.width / root.measureWidth().min, rect.height / root.measureHeight().min) * (1 - 1e-9)
                if exact > shrink, exact < tooBig {
                    if settle(in: rect, exact) { shrink = exact } else { _ = settle(in: rect, shrink) }
                }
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
    /// out again, and a frame is requested so that there is one. Returns whether anything did
    /// change that can move or resize something.
    private func readModel() -> Bool {
        withObservationTracking {
            let sheet = sheet()
            return root.readModel(sheet, inside: sheet.text)
        } onChange: { [weak self, modelChanged] in
            modelChanged.isSet = true  // at once: a frame may be drawn before the task runs
            Task { @MainActor in self?.context?.frames.requestFrame() }
        }
    }
}
