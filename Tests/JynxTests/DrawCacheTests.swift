@testable import Jynx
@testable import Jynx2D
import Observation
import Testing

@Observable @MainActor
private final class Shown {
    var title = "a"
    var other = 0
}

@MainActor
@Suite struct DrawCacheTests {
    private let cache = DrawCache()
    private let frames = FrameScheduler(policy: .onDemand)
    private let shown = Shown()

    private func key(width: Double = 20, scale: Double = 1, glyphs: Int = 0, x: Double = 0) -> DrawCache.Key {
        var geometry = LayerGeometry(rect: Rect(x: x, y: 0, width: width, height: 10))
        geometry.originX = x
        geometry.scale = scale
        return DrawCache.Key(geometry: geometry.inCorner, glyphs: glyphs)
    }

    /// Whether asking for the recording draws.
    private func draws(_ key: DrawCache.Key) -> Bool {
        var hasDrawn = false
        _ = cache.recording(for: key, frames: frames) {
            hasDrawn = true
            _ = shown.title
            return CanvasRecording()
        }
        return hasDrawn
    }

    @Test func drawsOnceUntilSomethingItReadChanges() async {
        #expect(draws(key()))
        #expect(!draws(key()))
        shown.other = 1  // not read
        #expect(!draws(key()))
        frames.frameWillRender()
        shown.title = "b"
        #expect(draws(key()))  // at once, before the main actor has done anything else
        #expect(!draws(key()))
        shown.title = "c"  // and it goes on following it
        #expect(draws(key()))
        for _ in 0..<20 { await Task.yield() }
        #expect(!frames.needsFrame)  // the changes have been drawn already
        shown.title = "d"
        for _ in 0..<20 where !frames.needsFrame { await Task.yield() }
        #expect(frames.needsFrame)
    }

    @Test func trackingRequestsAFrameUnlessOneHasStarted() async {
        func settle() async { for _ in 0..<20 where !frames.needsFrame { await Task.yield() } }
        frames.frameWillRender()
        #expect(frames.tracking { shown.title } == "a")
        shown.title = "b"
        await settle()
        #expect(frames.needsFrame)
        frames.frameWillRender()
        _ = frames.tracking { shown.title }
        frames.frameWillRender()
        shown.title = "c"  // during a frame's `update`: it is about to be drawn
        await settle()
        #expect(!frames.needsFrame)
    }

    @Test func movingDoesNotDrawAgainButResizingDoes() {
        #expect(draws(key(x: 5)))
        #expect(!draws(key(x: 300)))
        #expect(draws(key(width: 21)))
        #expect(draws(key(width: 21, scale: 0.5)))
        #expect(draws(key(width: 21, scale: 0.5, glyphs: 1)))
        #expect(!draws(key(width: 21, scale: 0.5, glyphs: 1)))
    }

    @Test func checkingFindsWhatIsNotObservable() {
        DrawCache.isChecking = true
        defer { DrawCache.isChecking = false }
        var width: Float = 1
        func draw() {
            _ = cache.recording(for: key(), frames: frames) {
                var mesh = Mesh()
                _ = mesh.add(Vec2(width, 0), .zero, 0)
                return CanvasRecording(mesh: mesh, batches: [])
            }
        }
        draw()
        draw()
        #expect(!cache.isWrong)
        width = 2
        draw()
        #expect(cache.isWrong)
    }
}

@Suite struct MeshAppendTests {
    @Test func appendingMovesAndRenumbers() {
        var part = Mesh()
        let a = part.add(Vec2(1, 2), .zero, 7), b = part.add(Vec2(3, 4), .zero, 7), c = part.add(Vec2(5, 6), .zero, 7)
        part.triangle(a, b, c)
        var whole = part
        whole.append(part, dx: 10, dy: 20)
        #expect(whole.indices == [0, 1, 2, 3, 4, 5])
        #expect(whole.vertices.map(\.x) == [1, 3, 5, 11, 13, 15])
        #expect(whole.vertices.map(\.y) == [2, 4, 6, 22, 24, 26])
    }
}
