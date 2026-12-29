@testable import Jynx
import Observation
import Testing

private struct Controls: OptionSet {
    let rawValue: Int
    static let left = Controls(rawValue: 1), fire = Controls(rawValue: 2)
}

@MainActor
@Suite struct KeyStateTests {
    let router = LayerRouter()
    let app: StubLayer
    let hud: StubLayer

    init() {
        var unused: [String] = []
        app = StubLayer("app", log: &unused)
        hud = StubLayer("hud", log: &unused, region: (0, 100))
        app.takesKeys = false
        hud.takesKeys = false
        router.appSize = Size(width: 600, height: 400)
        router.base = app
        router.add(hud)
    }

    func watch(_ keys: Key...) -> KeyState {
        let state = KeyState(Set(keys))
        router.watchKeys(state)
        return state
    }

    @Test func followsAKeyAndUsesIt() {
        let space = watch(.space)
        #expect(!space.isDown)
        #expect(router.handle(.keyDown(.space)))
        #expect(space.isDown)
        #expect(router.handle(.keyDown(.space, isRepeat: true)))
        #expect(!router.handle(.keyDown(.tab)))   // not watched
        #expect(router.handle(.keyUp(.space)))
        #expect(!space.isDown)
        #expect(app.log == ["keyDown Space", "keyDown Space", "keyDown Tab", "keyUp Space"])  // it still hears of them
    }

    @Test func anyOfSeveralKeys() {
        let shift = watch(.shiftLeft, .shiftRight)
        _ = router.handle(.keyDown(.shiftLeft))
        _ = router.handle(.keyDown(.shiftRight))
        _ = router.handle(.keyUp(.shiftLeft))
        #expect(shift.isDown)
        _ = router.handle(.keyUp(.shiftRight))
        #expect(!shift.isDown)
    }

    @Test func optionsCombine() {
        let controls = KeyOptions([.arrowLeft: Controls.left, .letter("A"): .left, .space: .fire])
        router.watchKeys(controls)
        _ = router.handle(.keyDown(.arrowLeft))
        _ = router.handle(.keyDown(.letter("A")))
        _ = router.handle(.keyDown(.space))
        #expect(controls.current == [.left, .fire])
        _ = router.handle(.keyUp(.arrowLeft))
        #expect(controls.current == [.left, .fire])  // A still is
        _ = router.handle(.keyUp(.letter("A")))
        #expect(controls.current == .fire)
    }

    @Test func notWhatALayerAboveUses() {
        let space = watch(.space)
        hud.takesKeys = true
        _ = router.handle(.keyDown(.space))
        #expect(!space.isDown)
    }

    @Test func losingFocusLetsGo() {
        let space = watch(.space)
        _ = router.handle(.keyDown(.space))
        _ = router.handle(.focusLost)  // the HUD is told, not the app
        #expect(!space.isDown)
    }

    @Test func notWhileAModalIsShown() {
        let space = watch(.space), enter = watch(.enter)
        var unused: [String] = []
        let modal = StubLayer("modal", log: &unused)
        _ = router.handle(.keyDown(.space))
        _ = router.handle(.keyDown(.enter))
        router.pushModal(modal)
        #expect(!space.isDown && !enter.isDown)
        _ = router.handle(.keyUp(.space))
        router.popModal(modal)
        #expect(!space.isDown)
        #expect(enter.isDown)  // held all along
    }

    @Test func notifiesOnlyWhenItChanges() {
        let space = watch(.space)
        final class Count: @unchecked Sendable { var value = 0 }
        let changes = Count()
        func observe() { withObservationTracking { _ = space.isDown } onChange: { changes.value += 1 } }
        observe()
        _ = router.handle(.keyDown(.space))
        #expect(changes.value == 1)
        observe()
        _ = router.handle(.keyDown(.space))
        #expect(changes.value == 1)
        _ = router.handle(.keyUp(.space))
        #expect(changes.value == 2)
    }

    @Test func aStateNoLongerKeptLeavesTheKeyAlone() {
        var space: KeyState? = watch(.space)
        #expect(space?.isDown == false)
        space = nil
        #expect(!router.handle(.keyDown(.space)))
    }
}
