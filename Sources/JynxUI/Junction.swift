import Jynx
import Observation

/// What applies to an element from outside it, whatever its model.
@MainActor
struct Surroundings {
    let app: AppContext
    /// Whether everything around the element is enabled.
    var isEnabled: @MainActor () -> Bool = { true }
    let sheet: @MainActor () -> StyleSheet
    let focus: KeyboardFocus
    var startsFocused = false
    /// The nearest thing around the element that scrolls it.
    var scroll: ScrollState?
    /// Where the element was put.
    var place: @MainActor () -> Rect = { .zero }
    /// The states of the layers around the element.
    var states: @MainActor () -> [StyleTag] = { [] }
}

/// An element's style, where its layer can observe it.
@Observable @MainActor
private final class CurrentStyle {
    var value = Style()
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
    private let readArrangement: @MainActor (Style) -> any Arrangement
    private let readTags: @MainActor () -> [StyleTag]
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
    private var style = Style()
    private let currentStyle = CurrentStyle()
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
    /// What the arrangement needs, without the style's padding and minimum size.
    private var contentWidth = Extent(min: 0), contentHeight = Extent(min: 0)
    /// In the coordinates of the rect given to `Layout.arrange`.
    private(set) var rect = Rect.zero

    /// Which steps of the layout have to run even if they are given the same as last time. A
    /// change in an element makes the first one necessary for it and all those around it, and
    /// each step that runs makes the next one necessary. The rest of the tree keeps its results.
    private var needsWidth = true, needsPlaceX = true, needsHeight = true, needsPlaceY = true

    init<Model>(_ element: UIElement<Model>, model: @escaping @MainActor () -> Model) {
        children = element.makeChildren(model)
        readArrangement = { element.arrangement(model(), $0) }
        readTags = {
            element.tags.isEmpty ? [] : element.tags.filter { $0.when.map { model()[keyPath: $0] } ?? true }.map(\.tag)
        }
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
            makeLayer = { [currentStyle] around in
                make(LayerContext(findApp: { [app = around.app] in app }, findModel: model, isEnabled: around.isEnabled, sheet: around.sheet,
                                  layoutStyle: { currentStyle.value }, scroll: around.scroll, place: around.place, outerStates: around.states))
            }
        } else if let scroll {
            makeLayer = { around in ScrollLayer(scroll, sheet: around.sheet) }
        } else {
            makeLayer = nil
        }
    }

    /// The children that are there, as far as the arrangement is concerned.
    var shownChildren: [Junction] { children.filter { $0.isShown && (fitting == nil || $0 === fitting) } }

    /// The layers of this element and those in it, in the order they were described.
    var hosts: [HostLayer] { (host.map { [$0] } ?? []) + children.flatMap(\.hosts) }

    /// The elements around `target`, outermost first, each with the index of the child it is in.
    /// Nil if it isn't in this element.
    private func path(to target: HostLayer) -> [(junction: Junction, child: Int)]? {
        if host === target { return [] }
        for (index, child) in children.enumerated() {
            if let rest = child.path(to: target) { return [(self, index)] + rest }
        }
        return nil
    }

    /// Scrolls whatever `target` is in, as little as needed to show it.
    func reveal(_ target: HostLayer) {
        guard let path = path(to: target), let last = path.last else { return }
        // From the inside out, where it will be after the scrolling so far.
        let rect = last.junction.children[last.child].rect, height = rect.height
        var y = rect.y
        for (junction, _) in path.reversed() {
            guard let scroll = junction.scroll, let content = junction.children.first?.rect else { continue }
            let top = y - content.y
            scroll.offset = ScrollArrangement.offset(showing: top..<(top + height), from: scroll.offset,
                                                     height: junction.rect.height, contentHeight: content.height)
            y = junction.rect.y + top - scroll.offset
        }
    }

    /// Offers `key` to the layers around `target`, innermost first. Returns nil if none used it.
    func passOn(_ key: Key, from target: HostLayer) -> KeyUse? {
        for (junction, index) in (path(to: target) ?? []).reversed() {
            guard let host = junction.host else { continue }
            let successor = junction.successor(of: target, inRow: index)  // before the key removes anything
            if host.handle(key, fromChild: index) { return KeyUse(successor: successor) }
        }
        return nil
    }

    /// For a list: the control like `target` in the next row, or in the one before if it is in the last.
    private func successor(of target: HostLayer, inRow index: Int) -> HostLayer? {
        guard readRows != nil, let place = children[index].hosts.firstIndex(where: { $0 === target }),
              let row = [index + 1, index - 1].first(where: children.indices.contains) else { return nil }
        let hosts = children[row].hosts
        return place < hosts.count ? hosts[place] : nil
    }

    /// Reads what sizes depend on. `text` is the style of the text around this element. Returns
    /// whether anything changed that can move or resize something: a new colour can't.
    func readModel(_ sheet: StyleSheet, inside text: TextStyle) -> Bool {
        let wasShown = isShown
        isShown = readShown()
        guard isShown else { return wasShown }  // what's inside may not make sense now
        var isChanged = !wasShown
        let tags = readTags(), new = sheet.style(tags, inside: text)
        UnknownTags.check(tags, in: sheet)
        if new != style {  // observed: only a real change should redraw
            if new.padding != style.padding || new.minSize != style.minSize { isChanged = true }
            style = new
            currentStyle.value = new
        }
        let newArrangement: any Arrangement = scroll.map { ScrollArrangement(offset: $0.offset) } ?? readArrangement(style)
        if !newArrangement.equals(arrangement) {
            arrangement = newArrangement
            isChanged = true
        }
        if let readRows, updateRows(readRows(rows)) { isChanged = true }
        for child in children where child.readModel(sheet, inside: style.text) { isChanged = true }
        if isChanged { needsWidth = true }
        return isChanged
    }

    /// Replaces a list's children, and takes away the layers of those that are gone. Returns
    /// whether they are different ones, or in a different order.
    private func updateRows(_ new: Rows) -> Bool {
        guard !new.map(\.row).elementsEqual(children, by: ===) else { return false }
        let old = rows
        rows = Dictionary(uniqueKeysWithValues: new.map { ($0.item, $0.row) })
        children = new.map(\.row)
        for (id, row) in old where rows[id] == nil {
            for layer in row.layers ?? [] { group?.remove(layer) }
        }
        return true
    }

    // The four steps of `Arrangement`, over the whole tree: up, down, up, down.

    func measureWidth() -> Extent {
        guard needsWidth else { return width }
        needsWidth = false
        needsPlaceX = true
        fitting = nil
        let widths = shownChildren.map { $0.measureWidth() }
        if showsFirstFitting, let first = widths.first {
            // With more than the first one prefers, that one is shown, so its stretch counts.
            contentWidth = Extent(min: widths.map(\.min).min()!, preferred: first.preferred, stretch: first.stretch)
        } else {
            contentWidth = arrangement.width(children: widths)
        }
        width = Style.outer(contentWidth, padding: style.padding.horizontal, minimum: style.minSize.width)
        return width
    }

    func placeX(_ segment: Segment) {
        guard needsPlaceX || segment != Segment(start: rect.x, length: rect.width) else { return }
        if needsPlaceX || segment.length != rect.width { needsHeight = true }
        needsPlaceX = false
        rect.x = segment.start
        rect.width = segment.length
        if showsFirstFitting {
            fitting = nil
            let versions = shownChildren
            fitting = versions.first { $0.width.preferred <= rect.width + 0.01 } ?? versions.last
        }
        let shown = shownChildren
        let inside = insideX
        let parts = arrangement.placeX(in: inside.length, children: shown.map(\.width))
        for (child, part) in zip(shown, parts) {
            child.placeX(Segment(start: rect.x + inside.start + part.start, length: part.length))
        }
    }

    func measureHeight() -> Extent {
        guard needsHeight else { return height }
        needsHeight = false
        needsPlaceY = true
        contentHeight = arrangement.height(at: insideX.length, children: shownChildren.map { $0.measureHeight() })
        height = Style.outer(contentHeight, padding: style.padding.vertical, minimum: style.minSize.height)
        return height
    }

    /// Where the arrangement puts the children, from the element's left edge.
    private var insideX: Segment {
        Style.inner(contentWidth, in: rect.width, before: style.padding.left, after: style.padding.right, minimum: style.minSize.width)
    }

    func placeY(_ segment: Segment) {
        guard needsPlaceY || segment != Segment(start: rect.y, length: rect.height) else { return }
        needsPlaceY = false
        rect.y = segment.start
        rect.height = segment.length
        let shown = shownChildren
        let inside = Style.inner(contentHeight, in: rect.height, before: style.padding.top, after: style.padding.bottom, minimum: style.minSize.height)
        let parts = arrangement.placeY(in: inside.length, children: shown.map(\.height))
        for (child, part) in zip(shown, parts) {
            child.placeY(Segment(start: rect.y + inside.start + part.start, length: part.length))
        }
    }

    // Layers. An element without one passes its children's layers up to its parent.

    func makeLayers(in outer: Surroundings) -> [any Layer] {
        var around = outer
        around.startsFocused = outer.startsFocused || startsFocused
        if let readEnabled { around.isEnabled = { outer.isEnabled() && readEnabled() } }
        around.place = { [weak self] in self?.rect ?? .zero }
        if let makeLayer {
            let layer = makeLayer(around)
            around.states = { outer.states() + layer.states }
            host = HostLayer(layer, modelID: modelID, isEnabled: around.isEnabled,
                             focus: around.focus, startsFocused: around.startsFocused)
        }
        if let scroll { around.scroll = scroll }
        let inside = children.enumerated().flatMap { index, child in
            var around = around
            if let layer = host?.layer {
                around.states = { [states = around.states] in states() + layer.states(ofChild: index) }
            }
            return child.makeLayers(in: around)
        }
        let made: [any Layer]
        if let host, readRows != nil || scroll != nil || !inside.isEmpty {
            let overlay = host.layer.overlay
            overlay?.owner = host.layer
            let group = GroupLayer(context: around.app, root: host, sublayers: inside + (overlay.map { [$0] } ?? []))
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

    /// `origin` is the corner, in pixels, of the nearest layer above this one, which layers are
    /// placed in. Layers are rounded to whole pixels, so it is where that layer really is:
    /// otherwise the rounding would add up from one to the next.
    func placeLayers(origin: (x: Double, y: Double), scale: Double, isShown: Bool = true) {
        if let makeRowLayers {
            for row in children where row.layers == nil {
                for layer in makeRowLayers(row) { group?.add(layer) }
            }
        }
        var origin = origin
        let isShown = isShown && self.isShown
        host?.show(isShown)
        if let scroll {
            scroll.area = rect
            scroll.maxOffset = max(0, (children.first?.rect.height ?? 0) - rect.height)
        }
        if isShown, let layer = host?.layer {
            layer.placement = AnchoredPlacement(
                size: .fixed(width: rect.width * scale, height: rect.height * scale),
                offset: LayerOffset(x: rect.x * scale - origin.x, y: rect.y * scale - origin.y),
                scale: 1 / scale)
            layer.placed(size: Size(width: rect.width, height: rect.height), children: shownChildren.map {
                Rect(x: $0.rect.x - rect.x, y: $0.rect.y - rect.y, width: $0.rect.width, height: $0.rect.height)
            })
            origin = ((rect.x * scale).rounded(), (rect.y * scale).rounded())
        }
        for child in children {
            child.placeLayers(origin: origin, scale: scale, isShown: isShown && (fitting == nil || child === fitting))
        }
    }
}
