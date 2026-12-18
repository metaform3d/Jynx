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
/// How the app routes events among itself and its layers (the app is at the bottom):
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
    /// and how its coordinates map to the frame's pixels; nothing clips drawing to its rect,
    /// so clip to `geometry.rect` (or scissor to `geometry.pixelRect`) where that matters.
    /// `@Observable` state read here is tracked like the app's: changes draw another frame.
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry)
}

extension Layer {
    public var placement: LayerPlacement { .fill }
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
    /// Bottom to top.
    private(set) var layers: [any Layer] = []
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

    /// Bottom to top, app first.
    var all: [any Layer] { (base.map { [$0] } ?? []) + layers }

    /// Who gets keys now (if this app is active).
    var focused: (any Layer)? {
        if let chosenFocus, all.contains(where: { $0 === chosenFocus }) { return chosenFocus }
        return all.last { $0.acceptsFocus }
    }

    func add(_ layer: any Layer) {
        guard !layers.contains(where: { $0 === layer }) else { return }
        layers.append(layer)
        syncFocus()
    }

    func remove(_ layer: any Layer) {
        guard let index = layers.firstIndex(where: { $0 === layer }) else { return }
        if hovered === layer { hovered = nil; _ = layer.handle(.pointerExit) }
        if captured === layer { captured = nil; buttons = [] }
        keyTargets = keyTargets.filter { $0.value !== layer }
        layers.remove(at: index)
        syncFocus()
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
            for layer in all.reversed() where takesPointer(layer, x: s.x, y: s.y, geometries) {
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
            if depth < 32, let parent = placement.parent, parent !== layer,
               layers.contains(where: { $0 === parent }) {
                parentRect = resolve(parent, depth: depth + 1).rect
            }
            let geometry = LayerGeometry(placement: placement, in: parentRect)
            result[ObjectIdentifier(layer)] = geometry
            return geometry
        }
        for layer in layers { _ = resolve(layer, depth: 0) }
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
        all.last { takesPointer($0, x: x, y: y, geometries) }
    }

    /// The focused layer, then those below it that accept focus.
    private func keyChain() -> [any Layer] {
        guard isActive, let focused else { return [] }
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
