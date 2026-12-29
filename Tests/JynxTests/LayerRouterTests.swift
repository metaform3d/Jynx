@testable import Jynx
import Observation
import Testing

/// A layer covering `region` (or everything), recording its events.
@MainActor
final class StubLayer: Layer {
    let name: String
    var region: (x0: Double, x1: Double)?
    var takesKeys = true
    var focusable = true
    var log: [String]

    init(_ name: String, log: inout [String], region: (Double, Double)? = nil) {
        self.name = name
        self.region = region
        self.log = []
    }

    var placement: any LayerPlacement = FillPlacement()
    weak var parentLayer: (any Layer)?
    var zIndex = 0.0
    var acceptsFocus: Bool { focusable }
    func hitTest(x: Double, y: Double) -> Bool { region.map { x >= $0.x0 && x < $0.x1 } ?? true }
    var drawing: DrawStrategy { .nothing }

    func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerEnter: log.append("enter")
        case .pointerExit: log.append("exit")
        case .pointerMove(let p): log.append("move \(Int(p.x))")
        case .pointerDown(let p): log.append("down \(Int(p.x)),\(Int(p.y))")
        case .pointerUp: log.append("up")
        case .keyDown(let k, _): log.append("keyDown \(k)"); return takesKeys
        case .keyUp(let k): log.append("keyUp \(k)"); return takesKeys
        case .focusGained: log.append("focus")
        case .focusLost: log.append("blur")
        default: return false
        }
        return true
    }
}

@MainActor
@Suite struct LayerRouterTests {
    func make() -> (LayerRouter, app: StubLayer, hud: StubLayer) {
        var unused: [String] = []
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        let app = StubLayer("app", log: &unused)
        let hud = StubLayer("hud", log: &unused, region: (0, 100))  // a panel on the left
        router.base = app
        router.add(hud)
        return (router, app, hud)
    }

    @Test func pointerGoesToTheTopLayerThatWantsIt() {
        let (router, app, hud) = make()
        _ = router.handle(.pointerMove(PointerEvent(x: 50, y: 0, button: .none)))
        _ = router.handle(.pointerMove(PointerEvent(x: 150, y: 0, button: .none)))
        #expect(hud.log == ["focus", "enter", "move 50", "exit"])
        #expect(app.log == ["enter", "move 150"])
    }

    @Test func pressCapturesAndClickFocuses() {
        let (router, app, hud) = make()
        _ = router.handle(.pointerDown(PointerEvent(x: 150, y: 0, button: .primary)))
        _ = router.handle(.pointerMove(PointerEvent(x: 50, y: 0, button: .primary)))  // over the HUD, but captured
        _ = router.handle(.pointerUp(PointerEvent(x: 50, y: 0, button: .primary)))
        #expect(app.log == ["enter", "focus", "down 150,0", "move 50", "up", "exit"])
        #expect(hud.log == ["focus", "blur", "enter"])
    }

    @Test func keysGoToTheFocusedLayerThenDown() {
        let (router, app, hud) = make()
        hud.takesKeys = false
        _ = router.handle(.keyDown(.space))
        #expect(hud.log == ["focus", "keyDown Space"])
        #expect(app.log == ["keyDown Space"])  // the HUD didn't use it
        hud.takesKeys = true
        _ = router.handle(.keyDown(.tab))
        router.focus(nil)                       // the app takes focus...
        _ = router.handle(.keyUp(.tab))         // ...but the HUD took Tab's press, so it gets the release
        #expect(hud.log.suffix(3) == ["keyDown Tab", "blur", "keyUp Tab"])
        _ = router.handle(.keyDown(.enter))     // and keys now skip the HUD
        #expect(app.log.suffix(2) == ["focus", "keyDown Enter"])
    }

    @Test func losingWindowFocusTellsTheFocusedLayer() {
        let (router, app, hud) = make()
        _ = router.handle(.focusLost)
        #expect(hud.log == ["focus", "blur"])
        #expect(!router.handle(.keyDown(.space)))  // inactive: keys go nowhere
        _ = router.handle(.focusGained)
        #expect(hud.log == ["focus", "blur", "focus"])
        #expect(app.log.isEmpty)
    }

    @Test func removingALayerMovesFocusDown() {
        let (router, app, hud) = make()
        _ = router.handle(.pointerMove(PointerEvent(x: 50, y: 0, button: .none)))
        router.remove(hud)
        #expect(hud.log.suffix(2) == ["exit", "blur"])
        #expect(app.log == ["focus"])
    }
}

/// The mini-map from `AnchoredPlacement`'s documentation: a fifth of the screen's average side,
/// in the bottom-right corner, 20 pixels in, (0, 0) at its middle, 10 units per pixel.
@MainActor
func miniMapPlacement() -> AnchoredPlacement {
    AnchoredPlacement(
        size: LayerSize { p in let side = 0.2 * (p.width + p.height) / 2; return Size(width: side, height: side) },
        pin: .bottomRight, offset: LayerOffset(x: -20, y: -20),
        origin: .middleCenter, scale: 10)
}

@MainActor
@Suite struct LayerPlacementTests {
    let screen = Rect(x: 0, y: 0, width: 600, height: 400)

    @Test func miniMapSitsInTheCorner() {
        let g = miniMapPlacement().place(in: screen)
        #expect(g.rect == Rect(x: 480, y: 280, width: 100, height: 100))
        #expect(g.bounds == Rect(x: -500, y: -500, width: 1000, height: 1000))
        #expect(g.toLocal(x: 530, y: 330) == (0, 0))
        #expect(g.toLocal(x: 580, y: 380) == (500, 500))
        #expect(g.toPixels(x: -500, y: 250) == (480, 355))
        #expect(g.transform.apply(x: 500, y: -500) == (580, 280))
    }

    @Test func defaultFillsTheParentInItsPixels() {
        let parent = Rect(x: 10, y: 20, width: 300, height: 200)
        let g = FillPlacement().place(in: parent)
        #expect(g.rect == parent)
        #expect(g.toLocal(x: 10, y: 20) == (0, 0))
    }

    @Test func pinAndAnchorCanDiffer() {
        // Hanging below the parent: the layer's top-center on the parent's bottom-center.
        let g = AnchoredPlacement(size: .fixed(width: 60, height: 30), pin: .bottomCenter, anchor: .topCenter).place(in: screen)
        #expect(g.rect == Rect(x: 270, y: 400, width: 60, height: 30))
    }

    @Test func rectIsWholePixels() {
        let g = AnchoredPlacement(size: .fixed(width: 101, height: 101), pin: .middleCenter).place(in: screen)
        #expect(g.rect == Rect(x: 250, y: 150, width: 101, height: 101))  // 249.5...350.5 rounds to 250...351: the size is kept
        #expect(g.originX == 250)  // the default origin is the top-left corner
    }

    @Test func nonPositiveScaleFallsBackToOne() {
        let g = AnchoredPlacement(scale: 0).place(in: screen)
        #expect(g.scale == 1)
    }

    @Test func coordinatesCanBeTurned() {
        // (0, 0) in the middle, x down and y to the left, 2 pixels per unit.
        let g = LayerGeometry(rect: Rect(x: 100, y: 0, width: 200, height: 100), transform: Transform2D(a: 0, b: 2, c: -2, d: 0, tx: 200, ty: 50))
        #expect(g.toLocal(x: 200, y: 90) == (20, 0))
        #expect(g.toPixels(x: 20, y: 0) == (200, 90))
        #expect(g.scale == 0.5)
        #expect(g.bounds == Rect(x: -25, y: -50, width: 50, height: 100))
        #expect(g.toPixels(g.bounds) == g.rect)
        guard case .scroll(let s) = g.toLocal(.scroll(ScrollEvent(x: 200, y: 50, dx: 0, dy: 10))) else { return #expect(Bool(false)) }
        #expect(s.x == 0 && s.y == 0 && s.dx == 5 && s.dy == 0)
    }

    @Test func aTransformThatCantBeUndoneIsReplaced() {
        let g = LayerGeometry(rect: Rect(x: 10.4, y: 20, width: .infinity, height: 5), transform: .scale(x: 0, y: 1))
        #expect(g.rect == Rect(x: 10, y: 20, width: 0, height: 5))
        #expect(g.toLocal(x: 10, y: 20) == (0, 0))
    }
}

/// A layer that places itself: a square at `x`, as high as its parent.
@Observable @MainActor
private final class Slab: Layer, LayerPlacement {
    var x = 0.0
    var drawing: DrawStrategy { .nothing }
    var placement: any LayerPlacement { self }
    func place(in parent: Rect) -> LayerGeometry {
        LayerGeometry(rect: Rect(x: parent.x + x, y: parent.y, width: parent.height, height: parent.height), origin: .topLeft)
    }
}

@MainActor
@Suite struct ObservedPlacementTests {
    let router = LayerRouter()
    init() { router.appSize = Size(width: 600, height: 400) }

    /// Whether `change` is noticed by whoever asked where the layers are, as drawing does.
    func notices(_ change: () -> Void) -> Bool {
        let flag = AtomicFlag()
        withObservationTracking { _ = router.geometries() } onChange: { flag.isSet = true }
        change()
        return flag.isSet
    }

    @Test func aLayerCanPlaceItself() {
        let slab = Slab()
        router.add(slab)
        #expect(notices { slab.x = 50 })
        #expect(router.geometry(of: slab)?.rect == Rect(x: 50, y: 0, width: 400, height: 400))
    }

    @Test func changingAPlacementIsNoticed() {
        var unused: [String] = []
        let map = StubLayer("map", log: &unused), placement = miniMapPlacement()
        map.placement = placement
        router.add(map)
        #expect(notices { placement.pin = .topLeft })
        #expect(notices { placement.scale = 2 })
        #expect(router.geometry(of: map)?.scale == 2)
    }
}

@MainActor
@Suite struct LayerRouterGeometryTests {
    func make() -> (LayerRouter, app: StubLayer, map: StubLayer) {
        var unused: [String] = []
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        let app = StubLayer("app", log: &unused)
        let map = StubLayer("map", log: &unused)
        map.placement = miniMapPlacement()
        router.base = app
        router.add(map)
        return (router, app, map)
    }

    @Test func pointerOutsideTheRectGoesBelow() {
        let (router, app, map) = make()
        _ = router.handle(.pointerDown(PointerEvent(x: 100, y: 100, button: .primary)))
        #expect(app.log.contains("down 100,100"))
        #expect(!map.log.contains { $0.hasPrefix("down") })
    }

    @Test func eventsArriveInLocalCoordinates() {
        let (router, _, map) = make()
        _ = router.handle(.pointerDown(PointerEvent(x: 480, y: 280, button: .primary)))
        _ = router.handle(.pointerMove(PointerEvent(x: 700, y: 330, button: .primary)))  // captured: still delivered, outside the bounds
        #expect(map.log.contains("down -500,-500"))
        #expect(map.log.contains("move 1700"))
    }

    @Test func childIsPlacedInItsParentsRect() {
        let (router, _, map) = make()
        var unused: [String] = []
        let pin = StubLayer("pin", log: &unused)
        pin.parentLayer = map
        pin.placement = AnchoredPlacement(size: .fraction(width: 0.5, height: 0.5), pin: .middleCenter)
        router.add(pin)
        #expect(router.geometry(of: pin)?.rect == Rect(x: 505, y: 305, width: 50, height: 50))
        router.appSize = Size(width: 1000, height: 800)  // the parent moves and grows, and the child with it
        #expect(router.geometry(of: map)?.rect == Rect(x: 800, y: 600, width: 180, height: 180))
        #expect(router.geometry(of: pin)?.rect == Rect(x: 845, y: 645, width: 90, height: 90))
    }

    @Test func parentCyclesEnd() {
        var unused: [String] = []
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        let a = StubLayer("a", log: &unused), b = StubLayer("b", log: &unused)
        a.parentLayer = b
        a.placement = AnchoredPlacement(size: .fraction(width: 0.5, height: 0.5))
        b.parentLayer = a
        b.placement = AnchoredPlacement(size: .fraction(width: 0.5, height: 0.5))
        let errors = usageErrors {
            router.add(a)
            router.add(b)
            #expect(router.geometry(of: a) != nil)
        }
        #expect(errors.contains { $0.contains("leads back to itself") })
    }

    @Test func aParentOutsideTheAppIsReported() {
        var unused: [String] = []
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        let stranger = StubLayer("stranger", log: &unused), child = StubLayer("child", log: &unused)
        child.parentLayer = stranger
        child.placement = AnchoredPlacement(size: .fraction(width: 0.5, height: 0.5))
        let errors = usageErrors {
            router.add(child)
            #expect(router.geometry(of: child)?.rect == Rect(x: 0, y: 0, width: 300, height: 200))  // in the app instead
        }
        #expect(!errors.isEmpty && errors.allSatisfy { $0.contains("isn't in the same stack") })
    }
}

@Suite struct SpriteLayerOrderTests {
    @Test func higherZIndexDrawsLater() {
        let order = spriteDrawOrder([(id: "top", zIndex: 10, sequence: 0), (id: "base", zIndex: 0, sequence: 1),
                                     (id: "middle", zIndex: 5, sequence: 2), (id: "below", zIndex: -1, sequence: 3)])
        #expect(order == ["below", "base", "middle", "top"])
    }

    @Test func equalZIndexKeepsTheOrderAdded() {
        let order = spriteDrawOrder([(id: 3, zIndex: 1, sequence: 2), (id: 1, zIndex: 1, sequence: 0), (id: 2, zIndex: 1, sequence: 1)])
        #expect(order == [1, 2, 3])
    }

    @Test func cullingOverlapIgnoresTouchingEdges() {
        let view = Rect(x: -500, y: -500, width: 1000, height: 1000)
        #expect(Rect(x: 490, y: 0, width: 20, height: 20).intersects(view))   // partly inside
        #expect(!Rect(x: 500, y: 0, width: 20, height: 20).intersects(view))  // touching the right edge
        #expect(!Rect(x: -600, y: -600, width: 50, height: 50).intersects(view))
    }
}

@Suite struct ClipRectTests {
    @Test func pixelRectsIntersect() {
        let clip = PixelRect(x: 100, y: 50, width: 200, height: 100)
        #expect(PixelRect(x: 0, y: 0, width: 800, height: 600).intersection(clip) == clip)  // a full-target scissor is cut to the clip
        #expect(PixelRect(x: 250, y: 100, width: 100, height: 100).intersection(clip) == PixelRect(x: 250, y: 100, width: 50, height: 50))
        #expect(PixelRect(x: 400, y: 0, width: 10, height: 10).intersection(clip).width == 0)
    }
}

@MainActor
@Suite struct LayerZIndexTests {
    func make(_ names: [(String, Double)]) -> (LayerRouter, app: StubLayer, [StubLayer]) {
        var unused: [String] = []
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        let app = StubLayer("app", log: &unused)
        router.base = app
        let layers = names.map { name, z in
            let layer = StubLayer(name, log: &unused)
            layer.zIndex = z
            router.add(layer)
            return layer
        }
        return (router, app, layers)
    }

    func names(_ router: LayerRouter) -> [String] { router.all.map { ($0 as! StubLayer).name } }

    @Test func stackedByZIndexThenOrderAdded() {
        let (router, _, _) = make([("hud", 2), ("world", 0), ("popup", 2), ("backdrop", -1), ("effects", 0)])
        #expect(names(router) == ["backdrop", "app", "world", "effects", "hud", "popup"])
    }

    @Test func pointerAndDefaultFocusGoToTheTop() {
        let (router, _, layers) = make([("high", 5), ("low", 1)])
        _ = router.handle(.pointerDown(PointerEvent(x: 10, y: 10, button: .primary)))
        #expect(layers[0].log.contains("down 10,10"))
        #expect(!layers[1].log.contains { $0.hasPrefix("down") })
        #expect(router.focused === layers[0])
    }

    @Test func changingZIndexRestacks() {
        let (router, _, layers) = make([("a", 0), ("b", 0)])
        #expect(names(router) == ["app", "a", "b"])
        layers[0].zIndex = 3
        #expect(names(router) == ["app", "b", "a"])
    }

    @Test func parentsDontAffectTheOrder() {
        let (router, _, layers) = make([("panel", 1), ("badge", -2)])
        layers[1].parentLayer = layers[0]
        layers[1].placement = AnchoredPlacement(size: .fixed(width: 10, height: 10))
        #expect(names(router) == ["badge", "app", "panel"])  // the child is placed in its parent but drawn far below it
    }
}
