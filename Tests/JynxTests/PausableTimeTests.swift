@testable import Jynx
import Testing

@Suite struct PausableTimeTests {
    /// A modal is up from 1 s, draws a frame at 2, and is dismissed at 10.
    @Test func leavesOutTheWholePause() {
        var time = PausableTime()
        let before = time.run(FrameTime(delta: 1, elapsed: 1, index: 1))
        #expect(before.elapsed == 1 && before.step == 1)
        time.pause(FrameTime(delta: 1, elapsed: 2, index: 2))
        let resumed = time.run(FrameTime(delta: 8, elapsed: 10, index: 3))
        #expect(resumed.elapsed == 1 && resumed.delta == 0 && !resumed.isContinuous)
        let next = time.run(FrameTime(delta: 0.5, elapsed: 10.5, index: 4))
        #expect(next.elapsed == 1.5 && next.step == 0.5)
    }
}
