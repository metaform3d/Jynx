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

@MainActor
struct ChildSchedulerTests {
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
