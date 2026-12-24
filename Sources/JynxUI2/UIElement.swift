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

    let arrangement: @MainActor (Model, Style) -> any Arrangement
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
    var makeLayer: MakeLayer?
    var tags: [(tag: StyleTag, when: KeyPath<Model, Bool>?)] = []
    /// Tags go on the element itself, not on one around it. Its own layer, if it has
    /// one, draws its style.
    var takesTags = false
    var enabledPath: KeyPath<Model, Bool>?
    var isShown: (@MainActor (Model) -> Bool)?

    /// `layer` makes the layer that draws this element and takes its input. It is called once,
    /// when the UI is first shown. The children's layers go on top of it.
    public init(_ arrangement: any Arrangement, _ children: [UIElement] = [], layer: MakeLayer? = nil) {
        self.arrangement = { _, _ in arrangement }
        makeChildren = { model in children.map { Junction($0, model: model) } }
        makeLayer = layer
    }

    /// An element whose size or arrangement depends on a value in the model. The UI is laid
    /// out again when the value changes.
    public init<Value>(sizedBy path: KeyPath<Model, Value>, _ arrangement: @escaping @MainActor (Value) -> any Arrangement,
                       _ children: [UIElement] = [], layer: MakeLayer? = nil) {
        self.arrangement = { model, _ in arrangement(model[keyPath: path]) }
        makeChildren = { model in children.map { Junction($0, model: model) } }
        makeLayer = layer
    }

    /// An element whose arrangement depends on its own style, as a stack's does on the gap. The
    /// padding and minimum size are applied around the arrangement, so it needn't know them.
    public init(_ children: [UIElement] = [], styled arrangement: @escaping @MainActor (Style) -> any Arrangement) {
        self.arrangement = { _, style in arrangement(style) }
        makeChildren = { model in children.map { Junction($0, model: model) } }
        makeLayer = nil
        takesTags = true
    }

    /// A control: a layer that draws the element's style itself, and takes its input. `kind` is
    /// its first tag, and `.tag` adds more to it. Its size can come from the style alone, with
    /// `minSize`.
    public init(_ kind: StyleTag, _ arrangement: any Arrangement = Border(.zero), _ children: [UIElement] = [], layer: @escaping MakeLayer) {
        self.init(arrangement, children, layer: layer)
        takesTags = true
        tags = [(kind, nil)]
    }

    /// A control whose arrangement depends on its own style, as `padding` and `minSize` needn't.
    public init(_ kind: StyleTag, _ children: [UIElement] = [], styled arrangement: @escaping @MainActor (Style) -> any Arrangement,
                layer: @escaping MakeLayer) {
        self.init(children, styled: arrangement)
        makeLayer = layer
        tags = [(kind, nil)]
    }

    /// The most general one, for elements whose arrangement depends on both.
    init(reading arrangement: @escaping @MainActor (Model, Style) -> any Arrangement, layer: MakeLayer?) {
        self.arrangement = arrangement
        makeChildren = { _ in [] }
        makeLayer = layer
    }

    /// An element around one for another model, which `find` gets from this one's.
    private init<Other>(around element: UIElement<Other>, _ find: @escaping @MainActor (Model) -> Other) {
        arrangement = { _, _ in Border(.zero) }
        makeChildren = { model in [Junction(element, model: { find(model()) })] }
        makeLayer = nil
    }
}

// MARK: - Kinds of element

extension UIElement {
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
    /// Says what the element is; the layout's `StyleSheet` says how that looks. They are applied
    /// in the order written, after those it has, so `.hStack(.row, [...]).tag(.current)` is a
    /// row changed by `current`.
    public func tag(_ tags: StyleTag...) -> UIElement { tagged(tags.map { ($0, nil) }) }

    /// A tag it has only while a value in the model is true. The UI is laid out again when that
    /// changes, since the tag can change sizes.
    public func tag(_ tag: StyleTag, when path: KeyPath<Model, Bool>) -> UIElement { tagged([(tag, path)]) }

    func tagged(_ tags: [(StyleTag, KeyPath<Model, Bool>?)]) -> UIElement {
        guard !tags.isEmpty else { return self }
        var element = takesTags ? self : UIElement([self]) { _ in Border(.zero) }
        element.tags += tags
        if element.makeLayer == nil { element.makeLayer = { context in BoxLayer { context.style() } } }
        return element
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
