import Jynx2D
import JynxCore
import JynxGPU

/// Something that draws over an app and takes part in its input: a UI, a HUD,
/// a debug overlay. Add one with `AppContext.addLayer(_:)`; the app then routes input to it,
/// updates it and draws it, with no relaying code in the app.
///
/// Each layer has a rect, placed in its parent layer's rect or in the app's area (the window,
/// or the `AppView` the app is embedded in), and coordinates of its own: see `LayerPlacement`.
/// It also conforms to a protocol for how it draws: `SharedDrawing` or `PassDrawing` (see `Drawing`).
/// By default it covers the app's whole area, with the app's pixels as coordinates. Positions
/// in its events, and in `hitTest`, are in its own coordinates.
///
/// Order: layers are stacked by `zIndex`, the app itself being at 0. Higher values draw later
/// and get the pointer first; equal values keep the order they were added in (after the app).
/// The order is global among the app's layers: a layer's parent only places its rect.
/// Modal layers (`AppContext.showModalLayer`) go above all of them, and while one is shown
/// it takes all the input: see `AppContext.addModalLayer`.
///
/// How the app routes events among itself and its layers:
/// - Pointer: to the top layer whose rect contains the point and whose `hitTest` says yes there
///   (the app takes whatever no layer does). The target gets `pointerEnter` / `pointerExit` as the pointer comes and goes.
///   A press captures the pointer for its target until the last button is released.
/// - Scrolling: top-down among those under the pointer (as for the pointer), until one uses it.
/// - Dragged files: top-down in the same way, until a `FileDropTarget` takes them.
/// - Keys and text: to the focused layer, then to those below it, until one uses them. A key's
///   release goes to whoever took its press. Clicking a layer focuses it; before any click, the
///   top layer is focused. Focus changes arrive as `focusGained` / `focusLost`.
@MainActor
public protocol Layer: AnyObject, Drawing {
    /// Where the layer is and what its coordinates are: `FillPlacement` by default, an
    /// `AnchoredPlacement`, one of your own, or the layer itself if it is a `LayerPlacement`. Used for every
    /// event and frame. Changes to the placement, and to other `@Observable` state that it reads, draw
    /// a new frame. After replacing it by another in a layer that isn't `@Observable`, request a frame.
    var placement: any LayerPlacement { get }
    /// The layer whose rect this one is placed in, one of the same app's (or of the same `GroupLayer`).
    /// Nil, the default, is the app's whole area (or the group's root). Only its rect counts: its
    /// coordinates don't affect this layer, nor does it affect the order. Keep it in a weak property.
    var parentLayer: (any Layer)? { get }
    /// Where the layer is in the stack: higher draws on top. The app is at 0, so layers at
    /// 0 or above draw over it (in the order added), and negative ones under it (then the
    /// app's drawing must keep what is already in the frame: no clearing).
    var zIndex: Double { get }
    /// Limit the layer's drawing to its rect (clears in its own render passes still fill the
    /// whole frame). False lets it draw anywhere.
    var clipsToRect: Bool { get }
    /// Whether the layer takes the pointer at (x, y), in its own coordinates. Only asked about
    /// points inside its rect. False lets the event through to what's below.
    func hitTest(x: Double, y: Double) -> Bool
    /// Can take keyboard focus. False: keys pass it by.
    var acceptsFocus: Bool { get }
    /// An input event. Return true if used.
    func handle(_ event: InputEvent) -> Bool
    /// `hitTest(x:y:)`, told where the layer is: what the stack holding it calls. A layer that
    /// needs its geometry for input (it can be inside a `GroupLayer`, where
    /// `AppContext.geometry(of:)` would have to search for it) implements this one. The default
    /// calls `hitTest(x:y:)`.
    func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool
    /// `handle(_:)`, told where the layer is (see `hitTest(x:y:in:)`). The default calls `handle(_:)`.
    func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool
    /// Start of each frame, after the app's `update`.
    func update(_ time: FrameTime)
    /// Where text is being typed in the layer now, in app pixels (a focused text field's frame),
    /// or nil when it isn't taking text. Asked about the focused layer after events and frames:
    /// on a phone or tablet, the browser shows its on-screen keyboard while there is an area,
    /// and keeps it in view. The default is nil.
    func textInputArea(in geometry: LayerGeometry) -> Rect?
    /// The user closed the on-screen keyboard: stop taking text (`textInputArea` should become
    /// nil), or the next tap anywhere opens it again. For the focused layer. The default does nothing.
    func endTextInput()
    /// The text fields that can be used now, for the platform to put its own over (see
    /// `RealTextField`). Asked after events and frames, only on phones and tablets in a browser. A
    /// field returned here leaves the editing to the platform. The default is none.
    func textFields(in geometry: LayerGeometry) -> [RealTextField]
}

extension Layer {
    public var placement: any LayerPlacement { FillPlacement() }
    public var parentLayer: (any Layer)? { nil }
    public var zIndex: Double { 0 }
    public var clipsToRect: Bool { false }
    public func hitTest(x: Double, y: Double) -> Bool { true }
    public var acceptsFocus: Bool { false }
    public func handle(_ event: InputEvent) -> Bool { false }
    public func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool { hitTest(x: x, y: y) }
    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool { handle(event) }
    public func update(_ time: FrameTime) {}
    public func textInputArea(in geometry: LayerGeometry) -> Rect? { nil }
    public func endTextInput() {}
    public func textFields(in geometry: LayerGeometry) -> [RealTextField] { [] }
}

@MainActor
public final class EmptyLayer: Layer {
    public init() { }
    public var drawing: DrawStrategy { .nothing }
}

/// A layer holding layers of its own (`GroupLayer`), so `AppContext.geometry(of:)` can find them.
@MainActor
protocol LayerContainer: Layer {
    /// Where `layer`, one of this container's (at any depth), is, given the container's geometry.
    func geometry(of layer: any Layer, in geometry: LayerGeometry) -> LayerGeometry?
}

/// A stack of layers and the routing of input among them, as described on `Layer`: a bottom
/// layer (`base`) and layers added over it in `zIndex` order, placed in `area`. A `GroupLayer`
/// holds one; the app's `LayerRouter` is one with modal layers on top (through `layersAbove`
/// and `exclusiveLayer`).
@MainActor
class LayerStack {
    /// The bottom layer: the app itself, or a group's root.
    var base: (any Layer)?
    /// In the order added (see `all` for the stacking order).
    private var added: [any Layer] = []
    /// Whether the stack has keyboard focus (in the window, or among the layers holding it).
    private(set) var isActive: Bool
    /// The rect, in the pixels of whatever holds the stack, that layers without a parent are placed in.
    var area = Rect.zero
    /// Where the base is. Nil: `area`, with those pixels as its coordinates.
    var baseGeometry: LayerGeometry?

    fileprivate weak var hovered: (any Layer)?
    fileprivate weak var captured: (any Layer)?
    private var buttons: Set<PointerButton> = []
    /// Chosen by a click (or `focus`); nil means the top layer that accepts focus.
    private weak var chosenFocus: (any Layer)?
    /// The layer last sent `focusGained` (and not yet `focusLost`).
    private weak var told: (any Layer)?
    /// Who took the press of each key held now.
    private var keyTargets: [Key: any Layer] = [:] { didSet { syncKeyWatchers() } }
    /// Told which keys the base holds, for as long as someone else keeps them.
    private var keyWatchers: [WeakKeyWatcher] = []

    private struct WeakKeyWatcher { weak var watcher: (any KeyWatcher)? }

    init(isActive: Bool) {
        self.isActive = isActive
    }

    /// Layers stacked over all the others whatever their `zIndex`, bottom to top: the app's
    /// modals. None here; `LayerRouter` overrides it.
    var layersAbove: [any Layer] { [] }

    /// While set, the only layer that gets the pointer, focus and keys: the app's top modal.
    /// None here; `LayerRouter` overrides it.
    var exclusiveLayer: (any Layer)? { nil }

    /// Bottom to top: by `zIndex`, the base at 0 before layers added at 0, then the order
    /// added; then `layersAbove`.
    var all: [any Layer] {
        var entries = added.enumerated().map { (layer: $0.element, z: $0.element.zIndex, order: $0.offset) }
        if let base { entries.append((base, 0, -1)) }
        entries.sort { $0.z != $1.z ? $0.z < $1.z : $0.order < $1.order }
        return entries.map(\.layer) + layersAbove
    }

    /// The base and the ordinary layers, bottom to top: everything but `layersAbove`.
    var normal: [any Layer] { Array(all.dropLast(layersAbove.count)) }

    /// The layers (not the base), bottom to top.
    var layers: [any Layer] { all.filter { $0 !== base } }

    /// Every layer other than the base, in no particular order.
    private var members: [any Layer] { added + layersAbove }

    /// What may take the pointer: the exclusive layer alone while there is one.
    private var pointerCandidates: [any Layer] { exclusiveLayer.map { [$0] } ?? all }

    /// Who gets keys now (if the stack is active).
    var focused: (any Layer)? {
        if let exclusive = exclusiveLayer { return exclusive.acceptsFocus ? exclusive : nil }
        if let chosenFocus, all.contains(where: { $0 === chosenFocus }) { return chosenFocus }
        return all.last { $0.acceptsFocus }
    }

    /// Whether `layer` was added (as an ordinary layer).
    func contains(_ layer: any Layer) -> Bool { added.contains { $0 === layer } }

    func add(_ layer: any Layer) {
        guard !added.contains(where: { $0 === layer }) else { return }
        added.append(layer)
        syncFocus()
    }

    func remove(_ layer: any Layer) {
        guard let index = added.firstIndex(where: { $0 === layer }) else { return }
        forget(layer)
        added.remove(at: index)
        syncFocus()
    }

    /// Drops the hover, capture and held keys of a layer leaving the stack.
    fileprivate func forget(_ layer: any Layer) {
        if hovered === layer { hovered = nil; send(.pointerExit, to: layer) }
        if captured === layer { captured = nil; buttons = [] }
        keyTargets = keyTargets.filter { $0.value !== layer }
    }

    func focus(_ layer: (any Layer)?) {
        chosenFocus = layer ?? base
        syncFocus()
    }

    /// An event in the pixels `area` is in.
    func handle(_ event: InputEvent) -> Bool {
        syncFocus()
        let geometries = geometries()
        func send(_ event: InputEvent, to layer: any Layer) -> Bool { self.send(event, to: layer, geometries) }
        switch event {
        case .pointerEnter(let p), .pointerMove(let p):
            if let captured { return send(.pointerMove(p), to: captured) }
            let target = hit(x: p.x, y: p.y, geometries)
            setHovered(target, p, geometries)
            return target.map { send(.pointerMove(p), to: $0) } ?? false

        case .pointerExit:
            if captured == nil, let old = hovered { hovered = nil; _ = send(.pointerExit, to: old) }
            return false

        case .pointerDown(let p):
            if let captured {
                buttons.insert(p.button)
                return send(event, to: captured)
            }
            guard let target = hit(x: p.x, y: p.y, geometries) else { return false }
            setHovered(target, p, geometries)
            captured = target
            buttons = [p.button]
            if target.acceptsFocus { focus(target) }
            return send(event, to: target)

        case .pointerUp(let p):
            guard let target = captured, buttons.contains(p.button) else { return false }
            buttons.remove(p.button)
            let used = send(event, to: target)
            if buttons.isEmpty {
                captured = nil
                setHovered(hit(x: p.x, y: p.y, geometries), p, geometries)  // released over something else
            }
            return used

        case .scroll(let s):
            for layer in pointerCandidates.reversed() where takesPointer(layer, x: s.x, y: s.y, geometries) {
                if send(event, to: layer) { return true }
            }
            return false

        case .keyDown(let key, _):
            for layer in keyChain() {
                if layer === base, isWatched(key) {
                    keyTargets[key] = layer  // first, so that it already counts as held in the app's `handle`
                    _ = send(event, to: layer)
                    return true
                }
                if send(event, to: layer) {
                    keyTargets[key] = layer
                    return true
                }
            }
            return false

        case .keyUp(let key):
            if let taker = keyTargets.removeValue(forKey: key) {
                return send(event, to: taker) || taker === base && isWatched(key)
            }
            return keyChain().contains { send(event, to: $0) }

        case .text, .edit:
            return keyChain().contains { send(event, to: $0) }

        case .focusGained:
            isActive = true
            syncFocus()
            return true

        case .focusLost:
            isActive = false
            keyTargets = [:]
            syncFocus()
            return true
        }
    }

    /// Keeps `watcher` told which keys the base holds. It counts as using the keys watched.
    func watchKeys(_ watcher: any KeyWatcher) {
        keyWatchers.removeAll { $0.watcher == nil }
        keyWatchers.append(WeakKeyWatcher(watcher: watcher))
        syncKeyWatchers()
    }

    private func isWatched(_ key: Key) -> Bool {
        keyWatchers.contains { $0.watcher?.watches(key) == true }
    }

    /// Nothing is held while a modal has the keyboard; what still is counts again after it.
    private func syncKeyWatchers() {
        guard !keyWatchers.isEmpty else { return }
        let held = exclusiveLayer == nil ? Set(keyTargets.filter { $0.value === base }.keys) : []
        for entry in keyWatchers { entry.watcher?.update(held: held) }
    }

    /// Whether some layer takes the pointer at (x, y), in `area`'s pixels.
    func takesPointer(x: Double, y: Double) -> Bool {
        hit(x: x, y: y, geometries()) != nil
    }

    /// `event` (in `area`'s pixels) to `layer`, in its own coordinates and told its geometry.
    private func send(_ event: InputEvent, to layer: any Layer, _ known: [ObjectIdentifier: LayerGeometry]? = nil) -> Bool {
        let geometry = (known ?? geometries())[ObjectIdentifier(layer)] ?? LayerGeometry(rect: area)
        return layer.handle(geometry.toLocal(event), in: geometry)
    }

    fileprivate func send(_ event: InputEvent, to layer: any Layer) {
        _ = send(event, to: layer, nil)
    }

    /// Every layer's geometry (the base's too), by `ObjectIdentifier`.
    func geometries() -> [ObjectIdentifier: LayerGeometry] {
        let baseGeometry = self.baseGeometry ?? LayerGeometry(rect: area)
        var result: [ObjectIdentifier: LayerGeometry] = [:]
        if let base { result[ObjectIdentifier(base)] = baseGeometry }
        func resolve(_ layer: any Layer, depth: Int) -> LayerGeometry {
            if let known = result[ObjectIdentifier(layer)] { return known }
            var parentRect = area
            // A parent outside this stack counts as none; the depth limit ends parent cycles.
            if let parent = layer.parentLayer {
                if parent === layer || depth >= 32 {
                    clientAPIUsageError("a layer's parentLayer leads back to itself; it's placed without one instead")
                } else if parent === base {
                    parentRect = baseGeometry.rect
                } else if members.contains(where: { $0 === parent }) {
                    parentRect = resolve(parent, depth: depth + 1).rect
                } else {
                    clientAPIUsageError("a layer's parentLayer isn't in the same stack of layers (the app's, or "
                                        + "the same GroupLayer); it's placed without one instead")
                }
            }
            let geometry = layer.placement.place(in: parentRect)
            result[ObjectIdentifier(layer)] = geometry
            return geometry
        }
        for layer in members { _ = resolve(layer, depth: 0) }
        return result
    }

    /// Where `layer` is: one of this stack's, or inside one of its groups.
    func geometry(of layer: any Layer) -> LayerGeometry? {
        let geometries = geometries()
        if let geometry = geometries[ObjectIdentifier(layer)] { return geometry }
        for member in members {
            if let container = member as? LayerContainer, let geometry = geometries[ObjectIdentifier(member)],
               let found = container.geometry(of: layer, in: geometry) {
                return found
            }
        }
        return nil
    }

    /// `layers` (some of `all`) in order, ready to draw.
    func parts(_ layers: ArraySlice<any Layer>, _ geometries: [ObjectIdentifier: LayerGeometry]) -> [DrawPart] {
        layers.map { layer in
            DrawPart(layer.drawing, in: geometries[ObjectIdentifier(layer)] ?? LayerGeometry(rect: area), clipsToRect: layer.clipsToRect)
        }
    }

    /// Whether `layer` takes the pointer at (x, y), in `area`'s pixels.
    private func takesPointer(_ layer: any Layer, x: Double, y: Double, _ geometries: [ObjectIdentifier: LayerGeometry]) -> Bool {
        guard let geometry = geometries[ObjectIdentifier(layer)], geometry.rect.contains(x: x, y: y) else { return false }
        let p = geometry.toLocal(x: x, y: y)
        return layer.hitTest(x: p.x, y: p.y, in: geometry)
    }

    /// The top layer taking the pointer at (x, y), in `area`'s pixels.
    private func hit(x: Double, y: Double, _ geometries: [ObjectIdentifier: LayerGeometry]) -> (any Layer)? {
        pointerCandidates.last { takesPointer($0, x: x, y: y, geometries) }
    }

    /// The top target at `drag` (in `area`'s pixels) that takes it.
    func fileDropSite(for drag: FileDrag) -> FileDropSite? {
        let geometries = geometries()
        for layer in pointerCandidates.reversed() where takesPointer(layer, x: drag.x, y: drag.y, geometries) {
            if let site = FileDropSite.find(in: layer, for: drag, geometries[ObjectIdentifier(layer)] ?? LayerGeometry(rect: area)) {
                return site
            }
        }
        return nil
    }

    /// The text fields in the layers that can get the pointer.
    func textFields() -> [RealTextField] {
        let geometries = geometries()
        return pointerCandidates.flatMap { layer in
            layer.textFields(in: geometries[ObjectIdentifier(layer)] ?? LayerGeometry(rect: area)).map { field in
                var outer = field
                outer.focus = { [weak self] in
                    self?.focus(layer)
                    field.focus()
                }
                return outer
            }
        }
    }

    /// Where the focused layer takes text, in app pixels (see `Layer.textInputArea(in:)`).
    func textInputArea() -> Rect? {
        guard isActive, let focused, let geometry = geometries()[ObjectIdentifier(focused)] else { return nil }
        return focused.textInputArea(in: geometry)
    }

    /// The focused layer, then those below it that accept focus.
    private func keyChain() -> [any Layer] {
        guard isActive, let focused else { return [] }
        if exclusiveLayer != nil { return [focused] }  // nothing else gets keys
        let layers = all
        guard let index = layers.firstIndex(where: { $0 === focused }) else { return [] }
        return [focused] + layers[..<index].reversed().filter { $0.acceptsFocus }
    }

    private func setHovered(_ layer: (any Layer)?, _ p: PointerEvent, _ geometries: [ObjectIdentifier: LayerGeometry]) {
        guard layer !== hovered else { return }
        let old = hovered
        hovered = layer
        if let old { _ = send(.pointerExit, to: old, geometries) }
        if let layer { _ = send(.pointerEnter(PointerEvent(x: p.x, y: p.y, button: .none)), to: layer, geometries) }
    }

    /// Tells layers when the focus (or the stack's activity) changes.
    fileprivate func syncFocus() {
        syncKeyWatchers()
        let target = isActive ? focused : nil
        guard target !== told else { return }
        let old = told
        told = target
        if let old { send(.focusLost, to: old) }
        if let target { send(.focusGained, to: target) }
    }
}

/// The app's stack: the app (`base`) and its layers in the app's area, and the modal layers
/// being shown over them.
@MainActor
final class LayerRouter: LayerStack {
    /// The app's area in pixels: where layers with no parent are placed.
    var appSize = Size.zero {
        didSet { area = Rect(x: 0, y: 0, width: appSize.width, height: appSize.height) }
    }

    /// Modal layers being shown, oldest first: above every other layer whatever its `zIndex`.
    /// While there are any, only the last gets input.
    private(set) var modals: [any Layer] = []

    override var layersAbove: [any Layer] { modals }
    override var exclusiveLayer: (any Layer)? { modals.last }

    init() { super.init(isActive: true) }

    /// Shows `layer` above everything, taking all input until it's popped. A press already in
    /// progress finishes where it started (the button that opened a modal gets its release).
    func pushModal(_ layer: any Layer) {
        modals.removeAll { $0 === layer }
        modals.append(layer)
        if captured == nil, let old = hovered, old !== layer {
            hovered = nil
            send(.pointerExit, to: old)
        }
        syncFocus()
    }

    func popModal(_ layer: any Layer) {
        guard let index = modals.firstIndex(where: { $0 === layer }) else { return }
        forget(layer)
        modals.remove(at: index)
        syncFocus()
    }
}
