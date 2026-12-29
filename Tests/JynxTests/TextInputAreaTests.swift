@testable import Jynx
import Testing

/// A layer typing into a fixed spot, in its own coordinates (which are app pixels here, as
/// in the default placement).
@MainActor
private final class Typing: Layer {
    var placement: any LayerPlacement
    var area: Rect?
    init(placement: any LayerPlacement = FillPlacement(), area: Rect?) { self.placement = placement; self.area = area }
    var acceptsFocus: Bool { true }
    var drawing: DrawStrategy { .nothing }
    func textInputArea(in geometry: LayerGeometry) -> Rect? {
        area.map { Rect(x: geometry.rect.x + $0.x, y: geometry.rect.y + $0.y, width: $0.width, height: $0.height) }
    }
}

@MainActor
@Suite struct TextInputAreaTests {
    func router() -> LayerRouter {
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        router.base = Typing(area: nil)
        return router
    }

    @Test func comesFromTheFocusedLayer() {
        let router = router()
        let panel = Typing(placement: AnchoredPlacement(size: .fixed(width: 200, height: 100), pin: .bottomRight), area: Rect(x: 10, y: 20, width: 50, height: 30))
        router.add(panel)
        #expect(router.textInputArea() == Rect(x: 410, y: 320, width: 50, height: 30))
        router.focus(nil)  // the app, which isn't typing
        #expect(router.textInputArea() == nil)
    }

    @Test func noneWhileTheAppIsInactive() {
        let router = router()
        router.add(Typing(area: Rect(x: 0, y: 0, width: 10, height: 10)))
        _ = router.handle(.focusLost)
        #expect(router.textInputArea() == nil)
        _ = router.handle(.focusGained)
        #expect(router.textInputArea() != nil)
    }

    @Test func aGroupPassesOnItsFocusedMember() {
        let router = router()
        let root = Typing(placement: AnchoredPlacement(size: .fraction(width: 0.5, height: 1), pin: .topRight), area: nil)
        let field = Typing(placement: AnchoredPlacement(size: .fixed(width: 100, height: 40), pin: .topLeft), area: Rect(x: 5, y: 5, width: 90, height: 30))
        let group = GroupLayer(frames: FrameScheduler(policy: .onDemand), context: nil, root: root, sublayers: [field])
        router.add(group)
        #expect(router.textInputArea() == Rect(x: 305, y: 5, width: 90, height: 30))
        group.focus(nil)  // the root, which isn't typing
        #expect(router.textInputArea() == nil)
    }

    @Test func aModalTakesOver() {
        let router = router()
        router.add(Typing(area: Rect(x: 0, y: 0, width: 10, height: 10)))
        let dialog = Typing(area: nil)
        router.pushModal(dialog)
        #expect(router.textInputArea() == nil)
        router.popModal(dialog)
        #expect(router.textInputArea() != nil)
    }
}
