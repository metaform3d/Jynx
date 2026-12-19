import Jynx2D
import JynxCore
import JynxGPU
import JynxUI

/// Something that draws over an app and takes part in its input: a UI (`UILayer`), a HUD,
/// a debug overlay. Add one with `AppContext.addLayer(_:)`; the app then routes input to it,
/// updates it and draws it, with no relaying code in the app.
///
/// Each layer has a rect, placed in its parent layer's rect or in the app's area (the window,
/// or the `AppView` the app is embedded in), and coordinates of its own: see `LayerPlacement`.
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
/// - Keys and text: to the focused layer, then to those below it, until one uses them. A key's
///   release goes to whoever took its press. Clicking a layer focuses it; before any click, the
///   top layer is focused. Focus changes arrive as `focusGained` / `focusLost`.
@MainActor
public protocol Layer: AnyObject {
    /// Where the layer is and what its coordinates are. Read for every event and frame, so a
    /// change applies from the next one; changes to `@Observable` state that it reads, in its
    /// size or offset, draw a new frame. After changing a stored placement, request a frame.
    var placement: LayerPlacement { get }
    /// Where the layer is in the stack: higher draws on top. The app is at 0, so layers at
    /// 0 or above draw over it (in the order added), and negative ones under it (then the
    /// app's drawing must keep what is already in the frame: no clearing).
    var zIndex: Double { get }
    /// Limit the layer's drawing to its rect: the frame's `clipRect` is set to it while the
    /// layer draws, so every render pass it records is cut to it (clears still fill the
    /// whole frame). False lets it draw anywhere.
    var clipsToRect: Bool { get }
    /// Whether the layer takes the pointer at (x, y), in its own coordinates. Only asked about
    /// points inside its rect. False lets the event through to what's below.
    func hitTest(x: Double, y: Double) -> Bool
    /// Can take keyboard focus. False: keys pass it by.
    var acceptsFocus: Bool { get }
    /// An input event. Return true if used.
    func handle(_ event: InputEvent) -> Bool
    /// Start of each frame, after the app's `update`.
    func update(_ time: FrameTime)
    /// Draws over what is already in `frame`, after the app and the layers below. Use
    /// `frame.renderPass(clear: nil)` to keep their drawing. `geometry` is where the layer is
    /// and how its coordinates map to the frame's pixels. Drawing is cut to its rect only if
    /// `clipsToRect` is true.
    /// `@Observable` state read here is tracked like the app's: changes draw another frame.
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry)
}

extension Layer {
    public var placement: LayerPlacement { .fill }
    public var zIndex: Double { 0 }
    public var clipsToRect: Bool { false }
    public func hitTest(x: Double, y: Double) -> Bool { true }
    public var acceptsFocus: Bool { false }
    public func handle(_ event: InputEvent) -> Bool { false }
    public func update(_ time: FrameTime) {}
}

/// Routes one app's input among the app (`base`) and its layers, as described on `Layer`.
@MainActor
final class LayerRouter {
    /// The app itself, below every layer.
    var base: (any Layer)?
    /// In the order added (see `all` for the stacking order).
    private var added: [any Layer] = []
    /// Modal layers being shown, oldest first: above every other layer whatever its `zIndex`.
    /// While there are any, only the last gets input.
    private(set) var modals: [any Layer] = []
    /// Whether this app has keyboard focus (in the window, or as an embedded view).
    private(set) var isActive = true
    /// The app's area in pixels: the rect of layers with no parent.
    var appSize = Size.zero

    private weak var hovered: (any Layer)?
    private weak var captured: (any Layer)?
    private var buttons: Set<PointerButton> = []
    /// Chosen by a click (or `focus`); nil means the top layer that accepts focus.
    private weak var chosenFocus: (any Layer)?
    /// The layer last sent `focusGained` (and not yet `focusLost`).
    private weak var told: (any Layer)?
    private var keyTargets: [Key: any Layer] = [:]

    /// Bottom to top: by `zIndex`, the app at 0 before layers added at 0, then the order added.
    var all: [any Layer] {
        var entries = added.enumerated().map { (layer: $0.element, z: $0.element.zIndex, order: $0.offset) }
        if let base { entries.append((base, 0, -1)) }
        entries.sort { $0.z != $1.z ? $0.z < $1.z : $0.order < $1.order }
        return entries.map(\.layer) + modals
    }

    /// The app and its ordinary layers, bottom to top: everything but the modals.
    var normal: [any Layer] { Array(all.dropLast(modals.count)) }

    /// What may take the pointer: the top modal alone while one is shown.
    private var pointerCandidates: [any Layer] { modals.last.map { [$0] } ?? all }

    /// The layers (not the app), bottom to top.
    var layers: [any Layer] { all.filter { $0 !== base } }

    /// Who gets keys now (if this app is active).
    var focused: (any Layer)? {
        if let top = modals.last { return top.acceptsFocus ? top : nil }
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

    /// Shows `layer` above everything, taking all input until it's popped. A press already in
    /// progress finishes where it started (the button that opened a modal gets its release).
    func pushModal(_ layer: any Layer) {
        modals.removeAll { $0 === layer }
        modals.append(layer)
        if captured == nil, let old = hovered, old !== layer {
            hovered = nil
            _ = old.handle(.pointerExit)
        }
        syncFocus()
    }

    func popModal(_ layer: any Layer) {
        guard let index = modals.firstIndex(where: { $0 === layer }) else { return }
        forget(layer)
        modals.remove(at: index)
        syncFocus()
    }

    /// Drops the hover, capture and held keys of a layer leaving the stack.
    private func forget(_ layer: any Layer) {
        if hovered === layer { hovered = nil; _ = layer.handle(.pointerExit) }
        if captured === layer { captured = nil; buttons = [] }
        keyTargets = keyTargets.filter { $0.value !== layer }
    }

    func focus(_ layer: (any Layer)?) {
        chosenFocus = layer ?? base
        syncFocus()
    }

    func handle(_ event: InputEvent) -> Bool {
        syncFocus()
        let geometries = geometries()
        /// `event` (app pixels) in `layer`'s coordinates.
        func local(_ event: InputEvent, for layer: any Layer) -> InputEvent {
            geometries[ObjectIdentifier(layer)]?.toLocal(event) ?? event
        }
        switch event {
        case .pointerEnter(let p), .pointerMove(let p):
            if let captured { return captured.handle(local(.pointerMove(p), for: captured)) }
            let target = hit(x: p.x, y: p.y, geometries)
            setHovered(target, p, geometries)
            return target.map { $0.handle(local(.pointerMove(p), for: $0)) } ?? false

        case .pointerExit:
            if captured == nil, let old = hovered { hovered = nil; _ = old.handle(.pointerExit) }
            return false

        case .pointerDown(let p):
            if let captured {
                buttons.insert(p.button)
                return captured.handle(local(event, for: captured))
            }
            guard let target = hit(x: p.x, y: p.y, geometries) else { return false }
            setHovered(target, p, geometries)
            captured = target
            buttons = [p.button]
            if target.acceptsFocus { focus(target) }
            return target.handle(local(event, for: target))

        case .pointerUp(let p):
            guard let target = captured, buttons.contains(p.button) else { return false }
            buttons.remove(p.button)
            let used = target.handle(local(event, for: target))
            if buttons.isEmpty {
                captured = nil
                setHovered(hit(x: p.x, y: p.y, geometries), p, geometries)  // released over something else
            }
            return used

        case .scroll(let s):
            for layer in pointerCandidates.reversed() where takesPointer(layer, x: s.x, y: s.y, geometries) {
                if layer.handle(local(event, for: layer)) { return true }
            }
            return false

        case .keyDown(let key):
            for layer in keyChain() where layer.handle(event) {
                keyTargets[key] = layer
                return true
            }
            return false

        case .keyUp(let key):
            if let taker = keyTargets.removeValue(forKey: key) { return taker.handle(event) }
            return keyChain().contains { $0.handle(event) }

        case .text:
            return keyChain().contains { $0.handle(event) }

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

    /// Every layer's geometry (the app's too), by `ObjectIdentifier`.
    func geometries() -> [ObjectIdentifier: LayerGeometry] {
        let app = Rect(x: 0, y: 0, width: appSize.width, height: appSize.height)
        var result: [ObjectIdentifier: LayerGeometry] = [:]
        if let base { result[ObjectIdentifier(base)] = LayerGeometry(rect: app) }
        func resolve(_ layer: any Layer, depth: Int) -> LayerGeometry {
            if let known = result[ObjectIdentifier(layer)] { return known }
            let placement = layer.placement
            var parentRect = app
            // A parent outside this app counts as none; the depth limit ends parent cycles.
            if let parent = placement.parent {
                if parent === layer || depth >= 32 {
                    clientAPIUsageError("a layer's placement.parent leads back to itself; it's placed in the app instead")
                } else if added.contains(where: { $0 === parent }) || modals.contains(where: { $0 === parent }) {
                    parentRect = resolve(parent, depth: depth + 1).rect
                } else if parent !== base {
                    clientAPIUsageError("a layer's placement.parent isn't one of this app's layers (add it with "
                                        + "addLayer); it's placed in the app instead")
                }
            }
            let geometry = LayerGeometry(placement: placement, in: parentRect)
            result[ObjectIdentifier(layer)] = geometry
            return geometry
        }
        for layer in added + modals { _ = resolve(layer, depth: 0) }
        return result
    }

    func geometry(of layer: any Layer) -> LayerGeometry? {
        geometries()[ObjectIdentifier(layer)]
    }

    /// Whether `layer` takes the pointer at (x, y), in app pixels.
    private func takesPointer(_ layer: any Layer, x: Double, y: Double, _ geometries: [ObjectIdentifier: LayerGeometry]) -> Bool {
        guard let geometry = geometries[ObjectIdentifier(layer)], geometry.rect.contains(x: x, y: y) else { return false }
        let p = geometry.toLocal(x: x, y: y)
        return layer.hitTest(x: p.x, y: p.y)
    }

    /// The top layer taking the pointer at (x, y), in app pixels.
    private func hit(x: Double, y: Double, _ geometries: [ObjectIdentifier: LayerGeometry]) -> (any Layer)? {
        pointerCandidates.last { takesPointer($0, x: x, y: y, geometries) }
    }

    /// The focused layer, then those below it that accept focus.
    private func keyChain() -> [any Layer] {
        guard isActive, let focused else { return [] }
        if !modals.isEmpty { return [focused] }  // nothing below a modal gets keys
        let layers = all
        guard let index = layers.firstIndex(where: { $0 === focused }) else { return [] }
        return [focused] + layers[..<index].reversed().filter { $0.acceptsFocus }
    }

    private func setHovered(_ layer: (any Layer)?, _ p: PointerEvent, _ geometries: [ObjectIdentifier: LayerGeometry]) {
        guard layer !== hovered else { return }
        let old = hovered
        hovered = layer
        _ = old?.handle(.pointerExit)
        if let layer {
            let enter = InputEvent.pointerEnter(PointerEvent(x: p.x, y: p.y, button: .none))
            _ = layer.handle(geometries[ObjectIdentifier(layer)]?.toLocal(enter) ?? enter)
        }
    }

    /// Tells layers when the focus (or this app's activity) changes.
    private func syncFocus() {
        let target = isActive ? focused : nil
        guard target !== told else { return }
        let old = told
        told = target
        _ = old?.handle(.focusLost)
        _ = target?.handle(.focusGained)
    }
}
