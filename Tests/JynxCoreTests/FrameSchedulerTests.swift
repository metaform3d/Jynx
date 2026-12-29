import Testing
@testable import JynxCore

@MainActor
struct FrameSchedulerTests {
    @Test func firstFrameIsDrawnThenIdle() {
        let frames = FrameScheduler(policy: .onDemand)
        #expect(frames.needsFrame)
        frames.frameWillRender()
        #expect(!frames.needsFrame)
    }

    @Test func requestFrameAsksForExactlyOneFrame() {
        let frames = FrameScheduler(policy: .onDemand)
        frames.frameWillRender()
        frames.requestFrame()
        frames.requestFrame()
        #expect(frames.needsFrame)
        frames.frameWillRender()
        #expect(!frames.needsFrame)
    }

    @Test func requestDuringAFrameSchedulesTheNext() {
        let frames = FrameScheduler(policy: .onDemand)
        frames.frameWillRender()
        frames.requestFrame()  // e.g. state changed while drawing
        #expect(frames.needsFrame)
    }

    @Test func continuousAlwaysNeedsFrames() {
        let frames = FrameScheduler(policy: .continuous)
        frames.frameWillRender()
        #expect(frames.needsFrame)
    }

    @Test func animationKeepsFramesComingUntilEnded() {
        let frames = FrameScheduler(policy: .onDemand)
        frames.frameWillRender()
        let token = frames.beginAnimation()
        for _ in 0..<3 {
            #expect(frames.needsFrame)
            frames.frameWillRender()
        }
        token.end()
        token.end()  // ending twice is harmless
        #expect(frames.activeAnimations == 0)
        #expect(!frames.needsFrame)
    }

    @Test func releasingATokenEndsItsAnimation() {
        let frames = FrameScheduler(policy: .onDemand)
        frames.frameWillRender()
        do {
            let token = frames.beginAnimation()
            #expect(token.isActive)
            #expect(frames.activeAnimations == 1)
        }
        #expect(frames.activeAnimations == 0)
        #expect(!frames.needsFrame)
    }

    @Test func wakesOnlyWhenAFrameBecomesNeeded() {
        let frames = FrameScheduler(policy: .onDemand)
        var wakes = 0
        frames.onWake = { wakes += 1 }
        frames.requestFrame()  // first frame already pending: no wake
        #expect(wakes == 0)
        frames.frameWillRender()
        frames.requestFrame()
        frames.requestFrame()
        #expect(wakes == 1)
        let token = frames.beginAnimation()
        #expect(wakes == 2)
        token.end()
    }
}

/// `FrameTime.isContinuous`, with a clock ticking as the runners do it.
@MainActor
struct FrameTimeTests {
    /// Draws frames, each some time after the last.
    private struct Runner {
        let frames: FrameScheduler
        var clock = FrameClock()
        var now = 100.0

        @MainActor mutating func frame(after seconds: Double, during: () -> Void = {}) -> FrameTime {
            now += seconds
            let time = clock.tick(now: now, isContinuous: frames.isContinuing)
            frames.frameWillRender()
            during()
            frames.frameDidRender()
            return time
        }
    }

    // Binary fractions, so that the sums are exact.
    let tick = 1.0 / 64

    @Test func continuousFromTheSecondFrame() {
        var run = Runner(frames: FrameScheduler(policy: .continuous))
        let first = run.frame(after: 0), second = run.frame(after: tick)
        #expect(!first.isContinuous && first.step == 0)
        #expect(second.isContinuous && second.step == tick)
    }

    @Test func framesOnDemandAreNot() {
        let frames = FrameScheduler(policy: .onDemand)
        var run = Runner(frames: frames)
        _ = run.frame(after: 0)
        frames.requestFrame()
        let time = run.frame(after: tick)
        #expect(!time.isContinuous)
        #expect(time.delta == tick && time.step == 0)
    }

    @Test func anAnimationStartsWithoutAJump() {
        let frames = FrameScheduler(policy: .onDemand)
        var run = Runner(frames: frames)
        _ = run.frame(after: 0)
        var token: AnimationToken? = frames.beginAnimation()
        let steps = [run.frame(after: 10).step, run.frame(after: tick).step]
        #expect(steps == [0, tick])
        // Stopped, and started again before another frame.
        token = nil
        #expect(token == nil && !frames.isContinuing)
        token = frames.beginAnimation()
        let again = [run.frame(after: 0.125).step, run.frame(after: tick).step]
        #expect(again == [0, tick])
        token?.end()
    }

    @Test func anAnimationBegunInAFrameGoesOnFromIt() {
        let frames = FrameScheduler(policy: .onDemand)
        var run = Runner(frames: frames)
        var token: AnimationToken?
        _ = run.frame(after: 0) { token = frames.beginAnimation() }
        let next = run.frame(after: tick)
        #expect(next.step == tick)
        token?.end()
    }

    @Test func pausesBreakIt() {
        let frames = FrameScheduler(policy: .continuous)
        var run = Runner(frames: frames)
        _ = run.frame(after: 0)
        frames.policy = .onDemand
        frames.policy = .continuous
        let resumed = run.frame(after: 0.125)
        #expect(resumed.step == 0)
        frames.framesWereInterrupted()  // a hidden tab
        let shown = run.frame(after: 0.125)
        #expect(shown.step == 0)
        let long = run.frame(after: 5), next = run.frame(after: tick)
        #expect(long.step == 0 && long.delta == 5)
        #expect(next.step == tick)
    }
}

@MainActor
struct ChildSchedulerTests {
    @Test func aChildOutOfSightIsInterrupted() {
        let parent = FrameScheduler(policy: .onDemand)
        let child = FrameScheduler(policy: .continuous, parent: parent)
        func frame(showing: Bool) {
            parent.frameWillRender()
            if showing {
                child.shownInParent()
                child.frameWillRender()
                child.frameDidRender()
            }
            parent.frameDidRender()
        }
        frame(showing: true)
        #expect(child.isContinuing && !parent.isContinuing)
        parent.frameWillRender()
        child.shownInParent()
        #expect(child.isContinuing)
        frame(showing: false)
        parent.frameWillRender()
        child.shownInParent()
        #expect(!child.isContinuing)
        child.frameDidRender()
        parent.framesWereInterrupted()
        #expect(!child.isContinuing)
    }

    @Test func childNeedsWakeAndCountForTheParent() {
        let parent = FrameScheduler(policy: .onDemand)
        var wakes = 0
        parent.onWake = { wakes += 1 }
        let child = FrameScheduler(policy: .onDemand, parent: parent)
        parent.frameWillRender()
        child.shownInParent()
        #expect(parent.needsFrame)  // the child's first frame
        #expect(!parent.needsOwnFrame)
        child.frameWillRender()
        #expect(!parent.needsFrame)
        child.requestFrame()
        #expect(wakes == 1)
        #expect(parent.needsFrame)
    }

    @Test func childrenThatArentShownAreIgnored() {
        let parent = FrameScheduler(policy: .onDemand)
        var wakes = 0
        parent.onWake = { wakes += 1 }
        let child = FrameScheduler(policy: .continuous, parent: parent)
        parent.frameWillRender()
        #expect(!parent.needsFrame)  // it was never drawn
        child.shownInParent()
        #expect(parent.needsFrame)
        child.frameWillRender()
        parent.frameWillRender()  // a frame without it
        #expect(!parent.needsFrame)
        child.requestFrame()
        #expect(wakes == 0)
        parent.requestFrame()
        parent.frameWillRender()
        child.shownInParent()
        #expect(parent.needsFrame)
    }
}
