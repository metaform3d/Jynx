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

struct MathTests {
    func approx(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 1e-4 }

    @Test func perspectiveMapsNearAndFarToZeroAndOne() {
        let p = Mat4.perspective(fovY: 1, aspect: 1.5, near: 0.5, far: 50)
        let near = p * Vec4(0, 0, -0.5, 1)
        let far = p * Vec4(0, 0, -50, 1)
        #expect(approx(near.z / near.w, 0))
        #expect(approx(far.z / far.w, 1))
    }

    @Test func lookAtPutsTheEyeAtTheOriginLookingDownMinusZ() {
        let view = Mat4.lookAt(eye: Vec3(3, 2, 5), target: Vec3(0, 0, 0))
        let eye = view * Vec4(3, 2, 5, 1)
        #expect(approx(eye.x, 0) && approx(eye.y, 0) && approx(eye.z, 0))
        let target = view * Vec4(0, 0, 0, 1)
        #expect(approx(target.x, 0) && approx(target.y, 0) && target.z < 0)
    }

    @Test func rotationFollowsTheRightHandRule() {
        let r = Mat4.rotation(angle: .pi / 2, axis: Vec3(0, 0, 1))
        let v = r * Vec4(1, 0, 0, 0)
        #expect(approx(v.x, 0) && approx(v.y, 1))
    }

    @Test func multiplicationComposesRightToLeft() {
        let m = Mat4.translation(Vec3(1, 0, 0)) * Mat4.scale(Vec3(2, 2, 2))
        let v = m * Vec4(1, 1, 1, 1)
        #expect(approx(v.x, 3) && approx(v.y, 2))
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
        #expect(parent.needsFrame)  // the child's first frame
        #expect(!parent.needsOwnFrame)
        child.frameWillRender()
        #expect(!parent.needsFrame)
        child.requestFrame()
        #expect(wakes == 1)
        #expect(parent.needsFrame)
    }

    @Test func pausedChildrenAreIgnored() {
        let parent = FrameScheduler(policy: .onDemand)
        parent.frameWillRender()
        var wakes = 0
        parent.onWake = { wakes += 1 }
        let child = FrameScheduler(policy: .continuous, parent: parent)
        child.isPaused = true
        #expect(!parent.needsFrame)
        child.requestFrame()
        #expect(wakes == 0)
        child.isPaused = false
        #expect(wakes == 1)
        #expect(parent.needsFrame)
    }
}
