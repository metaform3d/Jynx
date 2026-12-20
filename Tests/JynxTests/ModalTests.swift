@testable import Jynx
import Testing

@MainActor
@Suite struct ModalRouterTests {
    func make() -> (LayerRouter, app: StubLayer, hud: StubLayer, dialog: StubLayer) {
        var unused: [String] = []
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        let app = StubLayer("app", log: &unused)
        let hud = StubLayer("hud", log: &unused, region: (0, 100))
        hud.zIndex = 50
        let dialog = StubLayer("dialog", log: &unused, region: (200, 400))  // the middle of the window
        router.base = app
        router.add(hud)
        return (router, app, hud, dialog)
    }

    func move(_ router: LayerRouter, _ x: Double) { _ = router.handle(.pointerMove(PointerEvent(x: x, y: 10, button: .none))) }
    func down(_ router: LayerRouter, _ x: Double) { _ = router.handle(.pointerDown(PointerEvent(x: x, y: 10, button: .primary))) }
    func up(_ router: LayerRouter, _ x: Double) { _ = router.handle(.pointerUp(PointerEvent(x: x, y: 10, button: .primary))) }

    @Test func modalsAreAboveEveryZIndex() {
        let (router, app, hud, dialog) = make()
        router.pushModal(dialog)
        #expect(router.all.map { ($0 as! StubLayer).name } == ["app", "hud", "dialog"])
        #expect(router.normal.map { ($0 as! StubLayer).name } == ["app", "hud"])
        _ = (app, hud)
    }

    @Test func onlyTheModalGetsThePointer() {
        let (router, app, hud, dialog) = make()
        router.pushModal(dialog)
        app.log = []; hud.log = []; dialog.log = []
        move(router, 50)   // over the HUD: blocked
        down(router, 500)  // over the app: blocked
        up(router, 500)
        move(router, 300)  // over the dialog
        #expect(hud.log.isEmpty)
        #expect(app.log.isEmpty)
        #expect(dialog.log == ["enter", "move 300"])
    }

    @Test func onlyTheModalGetsKeys() {
        let (router, app, hud, dialog) = make()
        router.pushModal(dialog)
        dialog.takesKeys = false  // even keys it doesn't use stop there
        app.log = []; hud.log = []
        #expect(!router.handle(.keyDown(.escape)))
        #expect(hud.log.isEmpty && app.log.isEmpty)
        #expect(dialog.log.contains("focus"))
        #expect(dialog.log.contains { $0.hasPrefix("keyDown") })
    }

    @Test func hoverLeavesWhenAModalOpens() {
        let (router, _, hud, dialog) = make()
        move(router, 50)
        hud.log = []
        router.pushModal(dialog)
        #expect(hud.log == ["exit", "blur"])
    }

    @Test func aPressInProgressFinishesWhereItStarted() {
        let (router, _, hud, dialog) = make()
        down(router, 50)          // pressing a HUD button...
        router.pushModal(dialog)  // ...that opens a modal
        hud.log = []
        up(router, 50)
        #expect(hud.log.first == "up")
        move(router, 50)
        #expect(!hud.log.contains("move 50"))
    }

    @Test func stackedModalsLastInFirstOut() {
        let (router, _, hud, dialog) = make()
        var unused: [String] = []
        let confirm = StubLayer("confirm", log: &unused)
        router.pushModal(dialog)
        router.pushModal(confirm)
        dialog.log = []
        move(router, 300)
        _ = router.handle(.keyDown(.enter))
        #expect(dialog.log == ["blur"] || dialog.log.isEmpty)
        #expect(confirm.log.contains("move 300"))

        router.popModal(confirm)
        #expect(router.focused === dialog)
        router.popModal(dialog)
        #expect(router.focused === hud)  // the top layer again
        hud.log = []
        move(router, 50)
        #expect(hud.log.contains("move 50"))
    }

    @Test func fadeInProgress() {
        let stack = ModalStack()
        var unused: [String] = []
        stack.shown = [ModalStack.Entry(name: "a", layer: StubLayer("a", log: &unused), options: [.fade], completion: { _ in })]
        stack.update(FrameTime(delta: 0, elapsed: 10, index: 0))
        #expect(stack.shown[0].appearance == 0)
        stack.update(FrameTime(delta: 0.075, elapsed: 10.075, index: 1))
        #expect(abs(stack.shown[0].appearance - 0.5) < 1e-9)
        stack.update(FrameTime(delta: 1, elapsed: 11, index: 2))
        #expect(stack.shown[0].appearance == 1)
        #expect(!stack.pausesApp)
        stack.shown.append(ModalStack.Entry(name: "b", layer: StubLayer("b", log: &unused), options: [.onDemand], completion: { _ in }))
        #expect(stack.pausesApp)
    }

    @Test func aFactoryMakesAFreshLayerEachTime() {
        let stack = ModalStack()
        var unused: [String] = []
        var made = 0
        stack.registered["month"] = .factory {
            made += 1
            return StubLayer("month \(made)", log: &unused)
        }
        let first = stack.makeLayer(named: "month") as? StubLayer
        let second = stack.makeLayer(named: "month") as? StubLayer
        #expect(first?.name == "month 1")
        #expect(second?.name == "month 2")
        #expect(first !== second)
        #expect(stack.makeLayer(named: "missing") == nil)
    }

    @Test func aRegisteredLayerIsTheSameEachTime() {
        let stack = ModalStack()
        var unused: [String] = []
        let layer = StubLayer("settings", log: &unused)
        stack.registered["settings"] = .layer(layer)
        #expect(stack.makeLayer(named: "settings") === layer)
        #expect(stack.makeLayer(named: "settings") === layer)
        #expect(stack.name(of: layer) == "settings")
    }

    @Test func aFactoryLayerIsNamedOnlyWhileShown() {
        let stack = ModalStack()
        var unused: [String] = []
        stack.registered["month"] = .factory { StubLayer("month", log: &unused) }
        let layer = stack.makeLayer(named: "month")!
        #expect(stack.name(of: layer) == nil)
        stack.shown.append(ModalStack.Entry(name: "month", layer: layer, options: [], completion: { _ in }))
        #expect(stack.name(of: layer) == "month")
    }
}
