import Jynx2D
import JynxCore
import Observation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(WASILibc)
import WASILibc
#endif

/// Keeps what a `CachedDrawing` drew. The drawing runs again when:
/// - `@Observable` state that it read changes,
/// - it has a different size or scale (moving it doesn't matter), or
/// - the canvas has thrown away the glyphs it used.
@MainActor
public final class DrawCache {
    /// Everything else that the shapes depend on.
    struct Key: Equatable {
        /// Where the layer is, moved to the frame's corner.
        var geometry: LayerGeometry
        var glyphs: Int
    }

    /// Shown in messages.
    let name: String
    private var kept: (recording: CanvasRecording, key: Key, isStale: AtomicFlag)?
    /// A check found the drawing out of date when it shouldn't be.
    private(set) var isWrong = false

    /// `name` says whose it is in messages: the source file's, unless given.
    public init(_ name: String = #fileID) { self.name = name }

    /// What was kept, or what `make` draws if that is out of date. A frame is requested when
    /// something that `make` read changes, unless it is drawn again before that.
    func recording(for key: Key, frames: FrameScheduler, make: () -> CanvasRecording) -> CanvasRecording {
        if let kept, kept.key == key, !kept.isStale.isSet {
            if Self.isChecking { check(kept.recording, make()) }
            return kept.recording
        }
        let isStale = AtomicFlag()
        let recording = withObservationTracking { make() } onChange: { [weak self] in
            isStale.isSet = true  // at once: a frame may be drawn before the task runs
            Task { @MainActor in
                if self?.kept?.isStale === isStale { frames.requestFrame() }  // else it has been drawn since
            }
        }
        kept = (recording, key, isStale)
        return recording
    }

    /// Set by `JYNX_CHECK_CACHED`: draw everything again in every frame, and say what differs.
    static var isChecking = getenv("JYNX_CHECK_CACHED") != nil

    private func check(_ old: CanvasRecording, _ new: CanvasRecording) {
        guard !isWrong, !old.isSame(as: new) else { return }
        isWrong = true
        print("[Jynx] The cached drawing in \(name) is out of date: its draw uses something that changes without being "
              + "@Observable. Make that observable, or conform to SharedDrawing instead.")
    }
}
