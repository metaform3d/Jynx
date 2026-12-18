import Jynx2D
import JynxCore
import JynxGPU

/// One sprite kept by a `SpriteLayer`: what to draw and how (`sprite`, `info`), where it sits
/// in the drawing order (`zIndex`), whether to skip it (`isHidden`), and the client's own `data`.
public struct SpriteInstance<Data> {
    public var sprite: Sprite
    /// Position, angle, scale, image index and colour changes, in the layer's coordinates.
    public var info: SpriteInfo
    /// Drawing order: higher values draw later, on top. By convention the app below is at 0,
    /// so sprites at positive values sit above it. Equal values draw in the order added.
    public var zIndex: Double
    /// Skipped when drawing and picking, but kept.
    public var isHidden: Bool
    /// Whatever the client keeps with the sprite (velocity, health, a model object...).
    public var data: Data

    public init(sprite: Sprite, info: SpriteInfo, zIndex: Double = 0, isHidden: Bool = false, data: Data) {
        self.sprite = sprite; self.info = info; self.zIndex = zIndex; self.isHidden = isHidden; self.data = data
    }
}

extension SpriteInstance where Data == Void {
    public init(sprite: Sprite, info: SpriteInfo, zIndex: Double = 0, isHidden: Bool = false) {
        self.init(sprite: sprite, info: info, zIndex: zIndex, isHidden: isHidden, data: ())
    }
}

/// A layer of retained sprites: add them once, change them when they change, and the layer
/// draws them every frame it's drawn, in `zIndex` order (higher on top), skipping hidden ones and those wholly
/// outside its rect.
///
///     let world = SpriteLayer<Int, Enemy>(context: context)
///     context.addLayer(world)
///     world[7] = SpriteInstance(sprite: ship, info: SpriteInfo(x: 100, y: 80), zIndex: 1, data: Enemy())
///     world.update(7) { $0.info.x += 2; $0.data.health -= 1 }
///
/// Positions are in the layer's coordinates (see `LayerPlacement`: its origin and scale), so a
/// layer can be a world view, a mini-map or a HUD. Any change asks for a frame, so on-demand
/// apps redraw by themselves.
///
/// Input: by default the layer lets the pointer through to what's below. Set `takesPointer` to
/// catch it over visible sprites, and `onInput` to handle it; `sprite(atX:y:)` finds the sprite
/// under a point, ignoring pixels more transparent than `alphaCutoff` in sprites with a mask.
@MainActor
public final class SpriteLayer<ID: Hashable, Data>: Layer {
    public let context: AppContext
    public let canvas: Canvas
    /// Where the layer is, and its coordinates. See `LayerPlacement`.
    public var placement: LayerPlacement { didSet { changed() } }
    /// Where the layer is in the app's stack of layers (see `Layer.zIndex`; each sprite's own
    /// `zIndex` orders it within this layer).
    public var zIndex = 0.0 { didSet { changed() } }
    /// Cut drawing at the layer's rect, so sprites partly outside it end at its edges (on by
    /// default). Off, they draw whole; sprites wholly outside are skipped either way.
    public var clipsToRect = true { didSet { changed() } }
    /// Catch the pointer over visible sprites (otherwise it passes through to the layers below).
    public var takesPointer = false
    /// How opaque a sprite's pixel must be (0...1) to count for `sprite(atX:y:)` and the
    /// pointer, for sprites with a `mask`. 0 counts the whole rect.
    public var alphaCutoff = 0.5
    /// Input that reaches the layer, in its coordinates. Return true if used.
    public var onInput: (@MainActor (InputEvent) -> Bool)?
    /// Sprites drawn in the last frame, after hiding and culling (for tests and debugging).
    public private(set) var drawnCount = 0

    private struct Entry {
        var instance: SpriteInstance<Data>
        /// When it was added: breaks ties between equal `zIndex` values.
        let sequence: Int
    }
    private var entries: [ID: Entry] = [:]
    private var nextSequence = 0
    /// IDs in drawing order; nil after a change to which sprites there are or their `zIndex`.
    private var order: [ID]?

    public init(context: AppContext, placement: LayerPlacement = .fill) {
        self.context = context
        self.placement = placement
        canvas = Canvas(gpu: context.gpu)
    }

    // MARK: Instances

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }

    /// Every ID, in drawing order (back to front).
    public var ids: [ID] { drawOrder() }

    public func contains(_ id: ID) -> Bool { entries[id] != nil }

    /// The instance with `id`. Setting one adds it (on top of others at its `zIndex`) or
    /// replaces it (keeping its place among equal values); setting nil removes it.
    public subscript(id: ID) -> SpriteInstance<Data>? {
        get { entries[id]?.instance }
        set {
            if let newValue { set(id, newValue) } else { remove(id) }
        }
    }

    /// Adds a sprite, or replaces the one with this `id`.
    public func add(_ id: ID, sprite: Sprite, info: SpriteInfo, zIndex: Double = 0, isHidden: Bool = false, data: Data) {
        set(id, SpriteInstance(sprite: sprite, info: info, zIndex: zIndex, isHidden: isHidden, data: data))
    }

    /// Changes one instance in place. Returns false if there's none with `id`.
    @discardableResult
    public func update(_ id: ID, _ body: (inout SpriteInstance<Data>) -> Void) -> Bool {
        guard var entry = entries[id] else { return false }
        let zIndex = entry.instance.zIndex
        body(&entry.instance)
        if entry.instance.zIndex != zIndex { order = nil }
        entries[id] = entry
        changed()
        return true
    }

    /// Changes every instance in place (in no particular order): per-frame movement, for example.
    public func updateAll(_ body: (ID, inout SpriteInstance<Data>) -> Void) {
        guard !entries.isEmpty else { return }
        for id in Array(entries.keys) {
            guard var entry = entries[id] else { continue }
            let zIndex = entry.instance.zIndex
            body(id, &entry.instance)
            if entry.instance.zIndex != zIndex { order = nil }
            entries[id] = entry
        }
        changed()
    }

    /// Removes an instance and returns it.
    @discardableResult
    public func remove(_ id: ID) -> SpriteInstance<Data>? {
        guard let entry = entries.removeValue(forKey: id) else { return nil }
        order = nil
        changed()
        return entry.instance
    }

    public func removeAll() {
        guard !entries.isEmpty else { return }
        entries.removeAll()
        order = nil
        changed()
    }

    /// Calls `body` for each instance, back to front.
    public func forEach(_ body: (ID, SpriteInstance<Data>) -> Void) {
        for id in drawOrder() { if let entry = entries[id] { body(id, entry.instance) } }
    }

    /// The front-most visible sprite covering (x, y), in the layer's coordinates.
    public func sprite(atX x: Double, y: Double) -> ID? {
        drawOrder().last { id in
            guard let instance = entries[id]?.instance, !instance.isHidden, instance.info.dissolve < 1 else { return false }
            return instance.sprite.contains(x: x, y: y, instance.info, alphaCutoff: alphaCutoff)
        }
    }

    private func set(_ id: ID, _ instance: SpriteInstance<Data>) {
        if var entry = entries[id] {
            if entry.instance.zIndex != instance.zIndex { order = nil }
            entry.instance = instance
            entries[id] = entry
        } else {
            entries[id] = Entry(instance: instance, sequence: nextSequence)
            nextSequence += 1
            order = nil
        }
        changed()
    }

    private func changed() {
        context.frames.requestFrame()
    }

    private func drawOrder() -> [ID] {
        if let order { return order }
        let sorted = spriteDrawOrder(entries.map { (id: $0.key, zIndex: $0.value.instance.zIndex, sequence: $0.value.sequence) })
        order = sorted
        return sorted
    }

    // MARK: Layer

    public func hitTest(x: Double, y: Double) -> Bool {
        takesPointer && sprite(atX: x, y: y) != nil
    }

    public func handle(_ event: InputEvent) -> Bool {
        onInput?(event) ?? false
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        let bounds = geometry.bounds
        var drawn = 0
        canvas.withState {
            canvas.transform = geometry.transform
            for id in drawOrder() {
                guard let instance = entries[id]?.instance, !instance.isHidden, instance.info.dissolve < 1,
                      instance.sprite.bounds(instance.info).intersects(bounds) else { continue }
                canvas.drawSprite(instance.sprite, instance.info)
                drawn += 1
            }
        }
        drawnCount = drawn
        guard drawn > 0 else { return }
        frame.renderPass(clear: nil) { pass in canvas.render(in: pass) }
    }
}

extension SpriteLayer where Data == Void {
    /// Adds a sprite with no data, or replaces the one with this `id`.
    public func add(_ id: ID, sprite: Sprite, info: SpriteInfo, zIndex: Double = 0, isHidden: Bool = false) {
        add(id, sprite: sprite, info: info, zIndex: zIndex, isHidden: isHidden, data: ())
    }
}

/// Back to front: lowest `zIndex` first; equal values in the order they were added.
func spriteDrawOrder<ID>(_ items: [(id: ID, zIndex: Double, sequence: Int)]) -> [ID] {
    items.sorted { a, b in a.zIndex != b.zIndex ? a.zIndex < b.zIndex : a.sequence < b.sequence }.map(\.id)
}
