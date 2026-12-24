import Jynx

/// What applies to an element from outside it, whatever its model.
@MainActor
struct Surroundings {
    let app: AppContext
    /// Whether everything around the element is enabled.
    var isEnabled: @MainActor () -> Bool = { true }
    let theme: @MainActor () -> Theme
    let focus: KeyboardFocus
    var startsFocused = false
}

/// An element in the live tree, tied to where its model is found. The model's type isn't part of this one, so
/// a tree can hold elements for different models.
@MainActor
final class Junction {
    /// A list's children, by the item they show.
    typealias Rows = [(item: ObjectIdentifier, row: Junction)]

    /// Fixed, except in a list.
    private(set) var children: [Junction]
    // The element's parts, each looking up the model when called.
    private let readArrangement: @MainActor () -> any Arrangement
    private let readRows: (@MainActor (_ old: [ObjectIdentifier: Junction]) -> Rows)?
    private let readShown: @MainActor () -> Bool
    private let modelID: @MainActor () -> ObjectIdentifier
    private let readEnabled: (@MainActor () -> Bool)?
    private let makeLayer: (@MainActor (Surroundings) -> any PlaceableLayer)?

    private let scroll: ScrollState?
    private let startsFocused: Bool

    private let showsFirstFitting: Bool
    /// The one child to show, if `showsFirstFitting`. Nil until the width is known.
    private var fitting: Junction?

    private var arrangement: any Arrangement = Border(.zero)  // until `readModel`
    private var host: HostLayer?
    /// What this element and those in it put in the layers around them. Nil until made.
    private var layers: [any Layer]?
    /// For a list: the children by the item they show, where their layers go, and what is
    /// needed to make more.
    private var rows: [ObjectIdentifier: Junction] = [:]
    private var group: GroupLayer?
    private var makeRowLayers: (@MainActor (Junction) -> [any Layer])?
    private(set) var isShown = true
    private var width = Extent(min: 0), height = Extent(min: 0)
    /// In the coordinates of the rect given to `Layout.arrange`.
    private(set) var rect = Rect.zero

    init<Model>(_ element: UIElement<Model>, model: @escaping @MainActor () -> Model) {
        children = element.makeChildren(model)
        readArrangement = { element.arrangement(model()) }
        readShown = { element.isShown?(model()) ?? true }
        modelID = { ObjectIdentifier(model()) }
        if let read = element.readRows {
            readRows = { old in read(model(), old) }
        } else {
            readRows = nil
        }
        scroll = element.isScrolling ? ScrollState() : nil
        startsFocused = element.canStartFocused
        showsFirstFitting = element.showsFirstFitting
        if let path = element.enabledPath {
            readEnabled = { model()[keyPath: path] }
        } else {
            readEnabled = nil
        }
        if let make = element.makeLayer {
            makeLayer = { around in make(LayerContext(app: around.app, findModel: model, isEnabled: around.isEnabled, theme: around.theme)) }
        } else if let scroll {
            makeLayer = { around in ScrollLayer(around.app, scroll, theme: around.theme) }
        } else {
            makeLayer = nil
        }
    }

    /// The children that are there, as far as the arrangement is concerned.
    private var shownChildren: [Junction] { children.filter { $0.isShown && (fitting == nil || $0 === fitting) } }

    /// The layers of this element and those in it, in the order they were described.
    var hosts: [HostLayer] { (host.map { [$0] } ?? []) + children.flatMap(\.hosts) }

    func readModel() {
        isShown = readShown()
        guard isShown else { return }  // what's inside may not make sense now
        arrangement = scroll.map { ScrollArrangement(offset: $0.offset) } ?? readArrangement()
        if let readRows { updateRows(readRows(rows)) }
        for child in children { child.readModel() }
    }

    /// Replaces a list's children, and takes away the layers of those that are gone.
    private func updateRows(_ new: Rows) {
        let old = rows
        rows = Dictionary(uniqueKeysWithValues: new.map { ($0.item, $0.row) })
        children = new.map(\.row)
        for (id, row) in old where rows[id] == nil {
            for layer in row.layers ?? [] { group?.remove(layer) }
        }
    }

    // The four steps of `Arrangement`, over the whole tree: up, down, up, down.

    func measureWidth() -> Extent {
        fitting = nil
        let widths = shownChildren.map { $0.measureWidth() }
        if showsFirstFitting, let first = widths.first {
            // With more than the first one prefers, that one is shown, so its stretch counts.
            width = Extent(min: widths.map(\.min).min()!, preferred: first.preferred, stretch: first.stretch)
        } else {
            width = arrangement.width(children: widths)
        }
        return width
    }

    func placeX(_ segment: Segment) {
        rect.x = segment.start
        rect.width = segment.length
        if showsFirstFitting {
            let versions = shownChildren
            fitting = versions.first { $0.width.preferred <= rect.width + 0.01 } ?? versions.last
        }
        let shown = shownChildren
        let parts = arrangement.placeX(in: rect.width, children: shown.map(\.width))
        for (child, part) in zip(shown, parts) {
            child.placeX(Segment(start: rect.x + part.start, length: part.length))
        }
    }

    func measureHeight() -> Extent {
        height = arrangement.height(at: rect.width, children: shownChildren.map { $0.measureHeight() })
        return height
    }

    func placeY(_ segment: Segment) {
        rect.y = segment.start
        rect.height = segment.length
        let shown = shownChildren
        let parts = arrangement.placeY(in: rect.height, children: shown.map(\.height))
        for (child, part) in zip(shown, parts) {
            child.placeY(Segment(start: rect.y + part.start, length: part.length))
        }
    }

    // Layers. An element without one passes its children's layers up to its parent.

    func makeLayers(in outer: Surroundings) -> [any Layer] {
        var around = outer
        around.startsFocused = outer.startsFocused || startsFocused
        if let readEnabled { around.isEnabled = { outer.isEnabled() && readEnabled() } }
        if let makeLayer { 
            host = HostLayer(makeLayer(around), modelID: modelID, isEnabled: around.isEnabled,
                             focus: around.focus, startsFocused: around.startsFocused)
        }
        let inside = children.flatMap { $0.makeLayers(in: around) }
        let made: [any Layer]
        if let host, readRows != nil || scroll != nil || !inside.isEmpty {
            let group = GroupLayer(context: around.app, root: host, sublayers: inside)
            group.clipsToRect = scroll != nil
            self.group = group
            made = [group]
        } else {
            made = host.map { [$0] } ?? inside
        }
        if readRows != nil { makeRowLayers = { [around] row in row.makeLayers(in: around) } }
        layers = made
        return made
    }

    /// `origin` is the corner of the nearest layer above this one, which layers are placed in.
    func placeLayers(origin: (x: Double, y: Double), scale: Double, isShown: Bool = true) {
        if let makeRowLayers {
            for row in children where row.layers == nil {
                for layer in makeRowLayers(row) { group?.add(layer) }
            }
        }
        var origin = origin
        let isShown = isShown && self.isShown
        host?.show(isShown)
        if isShown, let layer = host?.layer {
            layer.placement = LayerPlacement(
                size: .fixed(width: rect.width * scale, height: rect.height * scale),
                offset: LayerOffset(x: (rect.x - origin.x) * scale, y: (rect.y - origin.y) * scale),
                scale: 1 / scale)
            layer.placed(size: Size(width: rect.width, height: rect.height), children: shownChildren.map {
                Rect(x: $0.rect.x - rect.x, y: $0.rect.y - rect.y, width: $0.rect.width, height: $0.rect.height)
            })
            origin = (rect.x, rect.y)
        }
        for child in children {
            child.placeLayers(origin: origin, scale: scale, isShown: isShown && (fitting == nil || child === fitting))
        }
    }
}
