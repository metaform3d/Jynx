import Jynx2D
import JynxCore
import JynxGPU

/// Layers that act as one: a root layer that sets the group's place, with sublayers over it.
/// The group takes a single place in its stack (by its own `zIndex`), and the sublayers'
/// `zIndex` values only order them among themselves and the root, which is at 0 (so a negative
/// one draws under the root). A map with markers and a legend, or a window with a title bar,
/// added and removed and moved about as a unit:
///
///     let map = GroupLayer(context: context, root: terrain, sublayers: [markers, legend])
///     map.zIndex = 5
///     context.addLayer(map)
///
/// - Place: the group's `placement` is the root's, and its coordinates are the root's.
///   Sublayers are placed in the root's rect (or in a sibling: their `parentLayer`).
/// - Input: a point is the group's if the root or a sublayer takes it there, within the root's
///   rect; inside the group it goes to the top one that does, as among the app's layers.
///   Keys go to the group's focused member, then down through the others, as in the app.
/// - Drawing: the root, then the sublayers, each cut to its rect if it asks; with `clipsToRect`
///   the whole group is cut to the root's rect.
///
/// Sublayers can be groups too. `AppContext.geometry(of:)` finds layers inside groups.
@MainActor
public final class GroupLayer: Layer {
    /// The app it's in (nil only in tests).
    public let context: AppContext?
    private let frames: FrameScheduler
    /// Sets the group's place and coordinates; drawn first (with sublayers at negative
    /// `zIndex` under it).
    public let root: any Layer
    /// Where the group is in the stack holding it.
    public var zIndex: Double { didSet { frames.requestFrame() } }
    /// Cut the whole group's drawing to the root's rect.
    public var clipsToRect = false { didSet { frames.requestFrame() } }
    private let stack = LayerStack(isActive: false)

    public convenience init(context: AppContext, root: any Layer, zIndex: Double = 0, sublayers: [any Layer] = []) {
        self.init(frames: context.frames, context: context, root: root, zIndex: zIndex, sublayers: sublayers)
    }

    init(frames: FrameScheduler, context: AppContext?, root: any Layer, zIndex: Double = 0, sublayers: [any Layer] = []) {
        self.frames = frames
        self.context = context
        self.root = root
        self.zIndex = zIndex
        stack.base = root
        for layer in sublayers { add(layer) }
    }

    /// The sublayers, bottom to top (by `zIndex`, then the order added).
    public var sublayers: [any Layer] { stack.layers }

    /// Adds a sublayer on top of the others with the same `zIndex`.
    public func add(_ layer: any Layer) {
        guard layer !== root else {
            clientAPIUsageError("GroupLayer.add: that's the group's root, which is already in it")
            return
        }
        guard layer !== self else {
            clientAPIUsageError("GroupLayer.add: a group can't contain itself")
            return
        }
        stack.add(layer)
        frames.requestFrame()
    }

    public func remove(_ layer: any Layer) {
        stack.remove(layer)
        frames.requestFrame()
    }

    /// Gives the group's keyboard focus to `layer` (one of its own), or to the root when nil.
    /// Keys reach it while the group itself is focused in its stack.
    public func focus(_ layer: (any Layer)?) {
        stack.focus(layer)
    }

    // MARK: Layer

    public var placement: any LayerPlacement { root.placement }
    public var parentLayer: (any Layer)? { root.parentLayer }

    public var acceptsFocus: Bool { stack.all.contains { $0.acceptsFocus } }

    public func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool {
        let p = geometry.toPixels(x: x, y: y)
        return placed(geometry).takesPointer(x: p.x, y: p.y)
    }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        placed(geometry).handle(geometry.toPixels(event))
    }

    /// Without a geometry (called directly, not by a stack): looked up in the app.
    public func hitTest(x: Double, y: Double) -> Bool {
        guard let geometry = context?.geometry(of: self) else { return false }
        return hitTest(x: x, y: y, in: geometry)
    }

    public func handle(_ event: InputEvent) -> Bool {
        guard let geometry = context?.geometry(of: self) else { return false }
        return handle(event, in: geometry)
    }

    public func update(_ time: FrameTime) {
        for layer in stack.all { layer.update(time) }
    }

    public var drawing: DrawStrategy {
        .parts { geometry in
            let stack = self.placed(geometry)
            return stack.parts(stack.all[...], stack.geometries())
        }
    }

    public func textInputArea(in geometry: LayerGeometry) -> Rect? {
        placed(geometry).textInputArea()
    }

    public func textFields(in geometry: LayerGeometry) -> [RealTextField] {
        placed(geometry).textFields()
    }

    public func endTextInput() { stack.focused?.endTextInput() }

    /// The stack, placed where the group is: sublayers in the root's rect, the root where the group is.
    private func placed(_ geometry: LayerGeometry) -> LayerStack {
        stack.area = geometry.rect
        stack.baseGeometry = geometry
        return stack
    }
}

extension GroupLayer: FileDropRelay {
    package func fileDropSite(for drag: FileDrag, in geometry: LayerGeometry) -> FileDropSite? {
        placed(geometry).fileDropSite(for: drag)
    }
}

extension GroupLayer: LayerContainer {
    func geometry(of layer: any Layer, in geometry: LayerGeometry) -> LayerGeometry? {
        placed(geometry).geometry(of: layer)
    }
}
