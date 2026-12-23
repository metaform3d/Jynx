import Jynx
import JynxUI2
import Testing

@Suite struct ClickTrackerTests {
    let bounds = Rect(x: 0, y: 0, width: 20, height: 20)

    func at(_ x: Double, _ button: PointerButton = .primary) -> PointerEvent { PointerEvent(x: x, y: 10, button: button) }

    @Test func pressAndReleaseInsideIsOneClick() {
        var click = ClickTracker()
        let clicked1 = click.handle(.pointerDown(at(10)), in: bounds)
        #expect(!clicked1)
        #expect(click.isPressed)
        let clicked2 = click.handle(.pointerUp(at(10)), in: bounds)
        #expect(clicked2)
        #expect(!click.isPressed)
        let clicked3 = click.handle(.pointerUp(at(10)), in: bounds)
        #expect(!clicked3)
    }

    @Test func releasingOutsideCancels() {
        var click = ClickTracker()
        _ = click.handle(.pointerDown(at(10)), in: bounds)
        _ = click.handle(.pointerMove(at(50, .none)), in: bounds)
        #expect(!click.isPressed)
        let clicked4 = click.handle(.pointerUp(at(50)), in: bounds)
        #expect(!clicked4)
    }

    @Test func draggingOutAndBackStillClicks() {
        var click = ClickTracker()
        _ = click.handle(.pointerDown(at(10)), in: bounds)
        _ = click.handle(.pointerMove(at(50, .none)), in: bounds)
        _ = click.handle(.pointerMove(at(10, .none)), in: bounds)
        #expect(click.isPressed)
        let clicked5 = click.handle(.pointerUp(at(10)), in: bounds)
        #expect(clicked5)
    }

    @Test func exitCancelsAPress() {
        var click = ClickTracker()
        _ = click.handle(.pointerDown(at(10)), in: bounds)
        _ = click.handle(.pointerExit, in: bounds)
        _ = click.handle(.pointerMove(at(10, .none)), in: bounds)
        #expect(!click.isPressed)
        let clicked = click.handle(.pointerUp(at(10)), in: bounds)
        #expect(!clicked)
    }

    @Test func otherButtonsDontClick() {
        var click = ClickTracker()
        _ = click.handle(.pointerDown(at(10, .secondary)), in: bounds)
        #expect(!click.isPressed)
        let clicked6 = click.handle(.pointerUp(at(10, .secondary)), in: bounds)
        #expect(!clicked6)
    }
}
