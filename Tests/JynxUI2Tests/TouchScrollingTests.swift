import Jynx
@testable import JynxUI2
import Testing

@MainActor
@Suite final class TouchScrollingTests {
    let frames = FrameScheduler(policy: .onDemand)
    let touch: TouchScrolling
    var isDragUsed = false
    var canScroll = true
    var cancelled = 0
    var scrolled = 0.0
    var now = ContinuousClock.now

    init() {
        touch = TouchScrolling(frames)
        touch.isDragUsed = { [unowned self] in isDragUsed }
        touch.cancelPress = { [unowned self] in cancelled += 1 }
    }

    /// Each event comes 10 ms after the last. Returns whether it was taken for scrolling.
    @discardableResult
    private func send(_ event: InputEvent) -> Bool {
        now += .milliseconds(10)
        return touch.takes(event, at: now, pixelsPerPoint: 1) { [unowned self] in
            if canScroll { scrolled += $0.dy }
            return canScroll
        }
    }

    private func finger(_ x: Double, _ y: Double, isTouch: Bool = true) -> PointerEvent { PointerEvent(x: x, y: y, button: .primary, isTouch: isTouch) }

    @Test func aFingerThatHardlyMovesIsATap() {
        #expect(!send(.pointerDown(finger(50, 100))))
        #expect(!send(.pointerMove(finger(53, 92))))
        #expect(!send(.pointerUp(finger(53, 92))))
        #expect(scrolled == 0 && cancelled == 0 && touch.speed == 0)
    }

    @Test func movingUpScrollsAndCancelsThePress() {
        send(.pointerDown(finger(50, 100)))
        #expect(send(.pointerMove(finger(50, 80))))
        #expect(cancelled == 1 && scrolled == 20)
        #expect(send(.pointerMove(finger(90, 85))))  // it follows the finger, back too
        #expect(cancelled == 1 && scrolled == 15)
        #expect(!send(.pointerUp(finger(90, 85))))  // whoever was pressed is told
    }

    @Test func movingSidewaysDoesNot() {
        send(.pointerDown(finger(50, 100)))
        #expect(!send(.pointerMove(finger(80, 85))))
        #expect(scrolled == 0 && cancelled == 0)
    }

    @Test func notIfTheControlUsesTheDrag() {
        isDragUsed = true
        send(.pointerDown(finger(50, 100)))
        #expect(!send(.pointerMove(finger(50, 50))))
        #expect(scrolled == 0 && cancelled == 0)
    }

    @Test func notIfNothingScrolls() {
        canScroll = false
        send(.pointerDown(finger(50, 100)))
        #expect(!send(.pointerMove(finger(50, 50))))
        #expect(cancelled == 0)
    }

    @Test func notWithAMouse() {
        send(.pointerDown(finger(50, 100, isTouch: false)))
        #expect(!send(.pointerMove(finger(50, 50, isTouch: false))))
        #expect(scrolled == 0 && cancelled == 0)
    }

    /// Ends moving at 1000 points a second.
    private func flick() {
        send(.pointerDown(finger(50, 200)))
        for i in 1...8 { send(.pointerMove(finger(50, 200 - 10 * Double(i)))) }
        send(.pointerUp(finger(50, 120)))
    }

    @Test func aFlickGoesOnAndSlowsDown() {
        flick()
        #expect(abs(touch.speed - 1000) < 150)
        #expect(frames.activeAnimations == 1)
        let start = scrolled
        for _ in 0..<400 { touch.update(1 / 60) }
        #expect((200...400).contains(scrolled - start))
        #expect(touch.speed == 0 && frames.activeAnimations == 0)
    }

    @Test func aTouchStopsAFlickAndPressesNothing() {
        flick()
        #expect(send(.pointerDown(finger(50, 100))))
        #expect(touch.speed == 0 && frames.activeAnimations == 0)
        #expect(send(.pointerMove(finger(50, 97))))  // and it can go on scrolling at once
        now += .milliseconds(200)
        send(.pointerUp(finger(50, 97)))
        #expect(!send(.pointerDown(finger(50, 100))))
    }

    @Test func holdingStillBeforeLiftingLeavesItThere() {
        send(.pointerDown(finger(50, 200)))
        for i in 1...8 { send(.pointerMove(finger(50, 200 - 10 * Double(i)))) }
        now += .milliseconds(200)
        send(.pointerUp(finger(50, 120)))
        #expect(touch.speed == 0)
    }
}
