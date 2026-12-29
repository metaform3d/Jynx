import Jynx
import JynxUI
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

    @Test func spaceClicksWhenReleasedAndEnterAtOnce() {
        var click = ClickTracker()
        let bounds = Rect(x: 0, y: 0, width: 10, height: 10)
        func send(_ events: InputEvent...) -> [Bool] { events.map { click.handle($0, in: bounds) } }
        let early = send(.keyUp(.space), .keyDown(.space))
        #expect(early == [false, false])
        #expect(click.isPressed)
        let released = send(.keyUp(.space), .keyDown(.space), .focusLost, .keyUp(.space))
        #expect(released == [true, false, false, false])  // leaving cancels it
        let enter = send(.keyDown(.enter), .keyDown(.enter, isRepeat: true), .keyUp(.enter), .keyDown(.enter))
        #expect(enter == [true, false, false, true])  // held down, it clicks once
    }

    /// Such as the Enter that opened the modal the button is in.
    @Test func aKeyHeldSinceBeforeDoesNotClick() {
        var click = ClickTracker()
        let clicked = [.keyDown(.enter, isRepeat: true), .keyDown(.space, isRepeat: true), .keyUp(.space)]
            .map { click.handle($0, in: bounds) }
        #expect(clicked == [false, false, false])
    }

    @Test func numpadEnterClicksLikeEnter() {
        var click = ClickTracker()
        let events: [InputEvent] = [.keyDown(.numpadEnter), .keyDown(.numpadEnter, isRepeat: true), .keyUp(.numpadEnter), .keyDown(.numpadEnter)]
        let clicked = events.map { click.handle($0, in: bounds) }
        #expect(clicked == [true, false, false, true])
        #expect(events.allSatisfy(ClickTracker.uses))
    }
}
