@testable import Jynx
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

    var placement = LayerPlacement.fill
    var acceptsFocus: Bool { focusable }
    func hitTest(x: Double, y: Double) -> Bool { region.map { x >= $0.x0 && x < $0.x1 } ?? true }
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {}

    func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerEnter: log.append("enter")
        case .pointerExit: log.append("exit")
        case .pointerMove(let p): log.append("move \(Int(p.x))")
        case .pointerDown(let p): log.append("down \(Int(p.x)),\(Int(p.y))")
        case .pointerUp: log.append("up")
        case .keyDown(let k): log.append("keyDown \(k)"); return takesKeys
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

/// The mini-map from `LayerPlacement`'s documentation: a fifth of the screen's average side,
/// in the bottom-right corner, 20 pixels in, (0, 0) at its middle, 10 units per pixel.
@MainActor
func miniMapPlacement(parent: (any Layer)? = nil) -> LayerPlacement {
    LayerPlacement(
        parent: parent,
        size: LayerSize { p in let side = 0.2 * (p.width + p.height) / 2; return Size(width: side, height: side) },
        pin: .bottomRight, offset: LayerOffset(x: -20, y: -20),
        origin: .middleCenter, scale: 10)
}

@MainActor
@Suite struct LayerPlacementTests {
    let screen = Rect(x: 0, y: 0, width: 600, height: 400)

    @Test func miniMapSitsInTheCorner() {
        let g = LayerGeometry(placement: miniMapPlacement(), in: screen)
        #expect(g.rect == Rect(x: 480, y: 280, width: 100, height: 100))
        #expect(g.bounds == Rect(x: -500, y: -500, width: 1000, height: 1000))
        #expect(g.toLocal(x: 530, y: 330) == (0, 0))
        #expect(g.toLocal(x: 580, y: 380) == (500, 500))
        #expect(g.toPixels(x: -500, y: 250) == (480, 355))
        #expect(g.transform.apply(x: 500, y: -500) == (580, 280))
    }

    @Test func defaultFillsTheParentInItsPixels() {
        let parent = Rect(x: 10, y: 20, width: 300, height: 200)
        let g = LayerGeometry(placement: .fill, in: parent)
        #expect(g.rect == parent)
        #expect(g.toLocal(x: 10, y: 20) == (0, 0))
    }

    @Test func pinAndAnchorCanDiffer() {
        // Hanging below the parent: the layer's top-center on the parent's bottom-center.
        let g = LayerGeometry(placement: LayerPlacement(size: .fixed(width: 60, height: 30), pin: .bottomCenter, anchor: .topCenter),
                              in: screen)
        #expect(g.rect == Rect(x: 270, y: 400, width: 60, height: 30))
    }

    @Test func rectIsWholePixels() {
        let g = LayerGeometry(placement: LayerPlacement(size: .fixed(width: 101, height: 101), pin: .middleCenter), in: screen)
        #expect(g.rect == Rect(x: 250, y: 150, width: 101, height: 101))  // 249.5...350.5 rounds to 250...351: the size is kept
        #expect(g.originX == 250)  // the default origin is the top-left corner
    }

    @Test func nonPositiveScaleFallsBackToOne() {
        let g = LayerGeometry(placement: LayerPlacement(scale: 0), in: screen)
        #expect(g.scale == 1)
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
        pin.placement = LayerPlacement(parent: map, size: .fraction(width: 0.5, height: 0.5), pin: .middleCenter)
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
        a.placement = LayerPlacement(parent: b, size: .fraction(width: 0.5, height: 0.5))
        b.placement = LayerPlacement(parent: a, size: .fraction(width: 0.5, height: 0.5))
        router.add(a)
        router.add(b)
        #expect(router.geometry(of: a) != nil)
    }
}
