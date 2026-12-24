import Jynx2D
import JynxCore
import JynxGPU
import Observation

/// Something that draws part of a frame, such as a `Layer`. How is up to it: conform to one of
/// the protocols for a way of drawing, and write its `draw`.
///
/// - `CachedDrawing`: shapes, text and images on a canvas, drawn again only when `@Observable`
///   state they depend on changes. The usual choice.
/// - `SharedDrawing`: the same, but drawn in every frame. For what changes in most frames
///   anyway, or depends on something that isn't observable.
/// - `PassDrawing`: render passes of its own, for anything else a GPU can do.
///
/// Its `draw` is given what that way of drawing needs, and nothing else.
@MainActor
public protocol Drawing {
    var drawing: DrawStrategy { get }
}

/// A way of drawing, with what does it. The protocols above make these; use them directly to
/// pass on something else's drawing, or to put several together.
public enum DrawStrategy {
    /// Draws in a render pass shared with its neighbours: those drawn just before and after it,
    /// if they share too. The system begins and ends the pass.
    case shared(@MainActor (SharedDrawContext) -> Void)
    /// The same, but what it drew is kept in the cache and used until that is out of date.
    case cached(DrawCache, @MainActor (SharedDrawContext) -> Void)
    /// Records its own render passes, which ends any shared one.
    case pass(@MainActor (PassDrawContext) -> Void)
    /// Several drawings in order, each its own way, worked out from where the whole is. They
    /// share with each other, and with the whole's neighbours.
    case parts(@MainActor (LayerGeometry) -> [DrawPart])

    /// Draws nothing.
    public static var nothing: DrawStrategy { .parts { _ in [] } }
}

/// One drawing among several.
public struct DrawPart {
    public var drawing: DrawStrategy
    public var geometry: LayerGeometry
    /// Cut the drawing to its rect.
    public var clipsToRect: Bool

    public init(_ drawing: DrawStrategy, in geometry: LayerGeometry, clipsToRect: Bool = false) {
        self.drawing = drawing
        self.geometry = geometry
        self.clipsToRect = clipsToRect
    }
}

/// Draws shapes, text and images, in a render pass shared with its neighbours. This is much
/// cheaper than passes of its own when there are many.
@MainActor
public protocol SharedDrawing: Drawing {
    /// Draws over what is already there. `@Observable` state read here is tracked: a change
    /// draws another frame.
    func draw(_ target: SharedDrawContext)
}

extension SharedDrawing {
    public var drawing: DrawStrategy { .shared { draw($0) } }
}

/// A `SharedDrawing` whose shapes are kept until something it depends on changes.
///
/// Its `draw` may use only what its layer never changes, `@Observable` state, and the
/// `bounds` it is given. If it uses anything else that changes, it goes on showing the old
/// drawing. Running with `JYNX_CHECK_CACHED=1` finds these mistakes.
@MainActor
public protocol CachedDrawing: SharedDrawing {
    /// Keeps the drawing: `let cache = DrawCache()`.
    var cache: DrawCache { get }
}

extension CachedDrawing {
    public var drawing: DrawStrategy { .cached(cache) { draw($0) } }
}

/// Draws with render passes of its own: custom pipelines, depth, offscreen targets.
@MainActor
public protocol PassDrawing: Drawing {
    /// Draws over what is already in the frame. Use `renderPass(clear: nil)` to keep it.
    /// `@Observable` state read here is tracked, as in `SharedDrawing`.
    func draw(_ target: PassDrawContext)
}

extension PassDrawing {
    public var drawing: DrawStrategy { .pass { draw($0) } }
}

/// What a `SharedDrawing` draws with.
@MainActor
public struct SharedDrawContext {
    /// Draws in the layer's own coordinates. For use within `draw` only.
    public let canvas: SharedCanvas
    /// Where the layer is, and how its coordinates map to the frame's pixels. A `CachedDrawing`
    /// can be moved without drawing again, so it always gets this as if the layer were in the
    /// frame's top-left corner.
    public let geometry: LayerGeometry
    /// The layer's rect in its own coordinates.
    public var bounds: Rect { geometry.bounds }
}

/// What a `PassDrawing` draws with.
@MainActor
public struct PassDrawContext {
    /// Its `clipRect` is set to the layer's rect if the layer clips.
    public let frame: GPUFrame
    /// Where the layer is, and how its coordinates map to the frame's pixels.
    public let geometry: LayerGeometry
    /// The layer's rect in its own coordinates.
    public var bounds: Rect { geometry.bounds }
}

extension FrameScheduler {
    /// Runs `read`, and requests a frame when `@Observable` state that it read changes.
    ///
    /// Not if a frame has started since: the change came before that one drew, or was read by it.
    ///
    /// Track the parts of a frame one after another, not inside each other: each time an inner
    /// one ends, Swift copies all that the outer one has read so far.
    func tracking<Result>(_ read: () -> Result) -> Result {
        let frame = frameCount
        return withObservationTracking(read) { [self] in
            // Called by the first change, on whichever thread made it.
            Task { @MainActor in if frameCount == frame { requestFrame() } }
        }
    }
}

/// Draws a series of drawings into a frame, gathering those that share into as few render
/// passes as their order allows. Call `finish` after the last.
@MainActor
final class DrawSequence {
    private let frame: GPUFrame
    private let canvas: Canvas
    private let frames: FrameScheduler

    init(_ frame: GPUFrame, canvas: Canvas, frames: FrameScheduler) {
        self.frame = frame
        self.canvas = canvas
        self.frames = frames
    }

    /// Requests a frame when `@Observable` state that this read changes.
    func draw(_ part: DrawPart) {
        var single: [(part: DrawPart, clip: PixelRect?)] = []
        frames.tracking { Self.split(part, clip: nil, into: &single) }
        for (part, clip) in single { draw(part, clip: clip) }
    }

    /// Takes `.parts` apart. `clip` is what those around it are cut to.
    private static func split(_ part: DrawPart, clip outer: PixelRect?, into single: inout [(part: DrawPart, clip: PixelRect?)]) {
        var clip = outer
        if part.clipsToRect { clip = outer?.intersection(part.geometry.pixelRect) ?? part.geometry.pixelRect }
        if case .parts(let find) = part.drawing {
            for inner in find(part.geometry) { split(inner, clip: clip, into: &single) }
        } else {
            single.append((part, clip))
        }
    }

    private func draw(_ part: DrawPart, clip: PixelRect?) {
        switch part.drawing {
        case .shared(let draw):
            canvas.record(transform: part.geometry.transform, clip: clip) {
                frames.tracking { draw(SharedDrawContext(canvas: canvas, geometry: part.geometry)) }
            }
        case .cached(let cache, let draw):
            let geometry = part.geometry.inCorner
            let recording = cache.recording(for: DrawCache.Key(geometry: geometry, glyphs: canvas.glyphGeneration), frames: frames) {
                canvas.recording(transform: geometry.transform) {
                    draw(SharedDrawContext(canvas: canvas, geometry: geometry))
                }
            }
            canvas.add(recording, x: Int(part.geometry.rect.x), y: Int(part.geometry.rect.y), clip: clip)
        case .pass(let draw):
            finish()  // what was recorded goes under it
            let frameClip = frame.clipRect
            if let clip { frame.clipRect = frameClip?.intersection(clip) ?? clip }
            frames.tracking { draw(PassDrawContext(frame: frame, geometry: part.geometry)) }
            frame.clipRect = frameClip
        case .parts:
            break  // taken apart already
        }
    }

    /// Draws what has been recorded, in one render pass.
    func finish() {
        guard canvas.hasRecording else { return }
        frame.renderPass(clear: nil) { canvas.render(in: $0) }
    }
}
