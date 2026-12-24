import Jynx
import Observation

/// One element in the description of a UI for a `Model`: an arrangement, its children, and a
/// layer if it shows something. A whole UI is one expression:
///
///     Layout(model, .vStack(gap: 12, [
///         .text(\.title),
///         .hStack([.toggle(\.isOn), .hSpacer(), .text("Done")]).enable(\.canFinish),
///     ]).padding(20))
///
/// A plain value never changes. Everything that does is a key path into the model, so whatever
/// the UI needs to know is a property there (computed ones, in an extension, for display logic).
/// The one exception is actions, which are closures given the model.
///
/// There is only this one type, so typing "." where an element is expected lists every kind,
/// and typing it after an element lists every modifier. Add your own to either list with an
/// extension: a static function for a kind, an ordinary one for a modifier.
@MainActor
public struct UIElement<Model: AnyObject & Observable> {
    public typealias MakeLayer = @MainActor (LayerContext<Model>) -> any PlaceableLayer

    let arrangement: @MainActor (Model) -> any Arrangement
    /// Makes the live children. They look the model up each time they need it, since it can
    /// become a different object (see `layout(_:_:)`).
    let makeChildren: @MainActor (_ model: @escaping @MainActor () -> Model) -> [Junction]
    /// For a list, instead of `makeChildren`: the rows it should have now, by item, using the
    /// old ones where it can. The element needs a layer.
    var readRows: (@MainActor (Model, _ old: [ObjectIdentifier: Junction]) -> Junction.Rows)?
    /// The junction gives it a `ScrollLayer`.
    var isScrolling = false
    /// Only the first child with the width it prefers is there.
    var showsFirstFitting = false
    /// What is in it may have the keyboard at first.
    var canStartFocused = false
    let makeLayer: MakeLayer?
    var enabledPath: KeyPath<Model, Bool>?
    var isShown: (@MainActor (Model) -> Bool)?

    /// `layer` makes the layer that draws this element and takes its input. It is called once,
    /// when the UI is first shown. The children's layers go on top of it.
    public init(_ arrangement: any Arrangement, _ children: [UIElement] = [], layer: MakeLayer? = nil) {
        self.arrangement = { _ in arrangement }
        makeChildren = { model in children.map { Junction($0, model: model) } }
        makeLayer = layer
    }

    /// An element whose size or arrangement depends on a value in the model. The UI is laid
    /// out again when the value changes.
    public init<Value>(sizedBy path: KeyPath<Model, Value>, _ arrangement: @escaping @MainActor (Value) -> any Arrangement,
                       _ children: [UIElement] = [], layer: MakeLayer? = nil) {
        self.arrangement = { arrangement($0[keyPath: path]) }
        makeChildren = { model in children.map { Junction($0, model: model) } }
        makeLayer = layer
    }

    /// An element around one for another model, which `find` gets from this one's.
    private init<Other>(around element: UIElement<Other>, _ find: @escaping @MainActor (Model) -> Other) {
        arrangement = { _ in Border(.zero) }
        makeChildren = { model in [Junction(element, model: { find(model()) })] }
        makeLayer = nil
    }
}

/// What an element's layer is made with: the app, access to the model, and the theme.
@MainActor
public struct LayerContext<Model: AnyObject & Observable> {
    public let app: AppContext
    let findModel: @MainActor () -> Model
    /// The element's model now. It can become a different object while the layer lives, so
    /// read it here when needed, or use `value` and `binding`; don't keep it.
    public var model: Model { findModel() }
    /// Whether the element and all those around it are enabled now (see `UIElement.enable`).
    /// For drawing: read there, a change redraws the layer. Input needs no check, since a
    /// disabled layer doesn't get any.
    public let isEnabled: @MainActor () -> Bool
    /// The colours to draw with now.
    public let theme: @MainActor () -> Theme

    /// The state for a look to draw.
    public func state(isPressed: Bool = false, isHovered: Bool = false) -> ControlState {
        let isEnabled = isEnabled()
        return ControlState(isPressed: isPressed, isHovered: isHovered && isEnabled, isEnabled: isEnabled, theme: theme())
    }

    public func state(_ click: ClickTracker) -> ControlState {
        state(isPressed: click.isPressed, isHovered: click.isHovered)
    }

    /// Reads a value from the model, each time it is called.
    public func value<Value>(_ path: KeyPath<Model, Value>) -> @MainActor () -> Value {
        { [findModel] in findModel()[keyPath: path] }
    }

    public func binding<Value>(_ path: ReferenceWritableKeyPath<Model, Value>) -> Binding<Value> {
        Binding(get: { [findModel] in findModel()[keyPath: path] }, set: { [findModel] in findModel()[keyPath: path] = $0 })
    }
}

// MARK: - Kinds of element

extension UIElement {
    public static func vStack(gap: Double = 8, alignment: Alignment = .start, _ children: [UIElement]) -> UIElement {
        UIElement(Stack(.vertical, gap: gap, alignment: alignment), children)
    }

    public static func hStack(gap: Double = 8, alignment: Alignment = .center, _ children: [UIElement]) -> UIElement {
        UIElement(Stack(.horizontal, gap: gap, alignment: alignment), children)
    }

    /// Empty space that takes up a row's slack.
    public static func hSpacer(rank: Int = 1) -> UIElement {
        UIElement(Box(width: Extent(min: 0, stretch: Stretch(rank: rank)), height: Extent(min: 0)))
    }

    /// Empty space that takes up a column's slack.
    public static func vSpacer(rank: Int = 1) -> UIElement {
        UIElement(Box(width: Extent(min: 0), height: Extent(min: 0, stretch: Stretch(rank: rank))))
    }

    /// Another layout, with its own model: a part of the UI that is about a different part of the
    /// app's state, or that is used in several places. Modifiers here use this layout's model:
    /// `.layout(player).show(\.isPlaying)`.
    ///
    /// The other layout serves as a description. Each place it is used makes its own layers, so
    /// it can appear more than once at a time; what the copies share is the model.
    public static func layout<Other>(_ layout: Layout<Other>) -> UIElement {
        let model = layout.model
        return UIElement(around: layout.element) { _ in model }
    }

    /// A layout for a type of model, shown for one that this layout's model has:
    ///
    ///     let person: UIElement<Person> = .hStack([.text(\.name), .toggle(\.isActive)])
    ///     ... .layout(person, \.currentPerson), .layout(person, \.nextPerson)
    ///
    /// When the property becomes a different object, the same controls show that one. A press
    /// in progress is cancelled, so it can't act on an object it didn't start on.
    public static func layout<Other>(_ element: UIElement<Other>, _ path: KeyPath<Model, Other>) -> UIElement {
        UIElement(around: element) { $0[keyPath: path] }
    }

    /// The same for a model that may be missing. While it is nil the layout isn't there, as
    /// with `show`.
    public static func layout<Other>(_ element: UIElement<Other>, _ path: KeyPath<Model, Other?>) -> UIElement {
        var last: Other?  // stands in after the model goes, until the next layout hides the element
        var result = UIElement(around: element) { model in
            if let current = model[keyPath: path] { last = current }
            guard let last else { preconditionFailure("the model of a layout was read while it is nil, before it was shown") }
            return last
        }
        result.isShown = { $0[keyPath: path] != nil }
        return result
    }
}

// MARK: - Modifiers: each wraps the element in another one

extension UIElement {
    public func padding(_ insets: EdgeInsets) -> UIElement { UIElement(Border(insets), [self]) }
    public func padding(_ all: Double) -> UIElement { padding(EdgeInsets(all: all)) }
    public func padding(horizontal: Double = 0, vertical: Double = 0) -> UIElement {
        padding(EdgeInsets(horizontal: horizontal, vertical: vertical))
    }

    /// The element, and everything in it, is dimmed and takes no input while the value is false.
    public func enable(_ path: KeyPath<Model, Bool>) -> UIElement {
        var element = UIElement(Border(.zero), [self])
        element.enabledPath = path
        return element
    }

    /// While the value is false the element isn't there: it takes no space, and in a stack no
    /// gap. Its layers are kept, with their state. Put this after modifiers like `padding`,
    /// which otherwise stay, around nothing.
    public func show(_ path: KeyPath<Model, Bool>) -> UIElement {
        var element = UIElement(Border(.zero), [self])
        element.isShown = { $0[keyPath: path] }
        return element
    }
}
