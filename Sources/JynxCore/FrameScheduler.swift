/// When an app draws.
public enum FramePolicy: Sendable {
    /// Every display refresh: games, simulations.
    case continuous
    /// Only when something asks: state changes, input, resizes, running animations.
    /// An idle app draws nothing and uses no CPU or GPU.
    case onDemand
}

/// Decides whether the next display refresh should produce a frame.
///
/// - `requestFrame()` asks for one frame. Changes to `@Observable` state that `draw` read
///   call it automatically.
/// - `beginAnimation()` keeps frames coming until the returned token is ended or released,
///   so an on-demand app animates smoothly and then goes idle again.
///
/// An app embedded in another (in an `AppView`) has a child scheduler: its needs count as
/// its parent's, so the window draws when either does, unless the child is paused (its view is
/// hidden or out of the tree).
@MainActor
public final class FrameScheduler {
    public var policy: FramePolicy {
        didSet { if policy == .continuous { wake() } }
    }

    private var requested = true  // the first frame
    /// How many frames have been started.
    public private(set) var frameCount = 0
    private var animations = 0
    public private(set) weak var parent: FrameScheduler?
    private var children: [WeakScheduler] = []
    /// A paused scheduler's needs don't reach its parent. Unpausing wakes the parent if needed.
    public var isPaused = false {
        didSet { if !isPaused, oldValue, needsFrame { wake() } }
    }

    /// Set by the platform runner: called when a frame becomes needed, so a loop waiting
    /// for events (native) or with no animation frame scheduled (browser) can start one.
    public var onWake: (@MainActor () -> Void)?

    public init(policy: FramePolicy, parent: FrameScheduler? = nil) {
        self.policy = policy
        self.parent = parent
        parent?.children.removeAll { $0.scheduler == nil }
        parent?.children.append(WeakScheduler(scheduler: self))
    }

    /// Whether the next display refresh should produce a frame (for this scheduler or an
    /// unpaused child).
    public var needsFrame: Bool {
        needsOwnFrame || children.contains { $0.scheduler.map { !$0.isPaused && $0.needsFrame } ?? false }
    }

    /// Whether this scheduler itself (not counting children) wants a frame.
    public var needsOwnFrame: Bool {
        policy == .continuous || animations > 0 || requested
    }

    /// Number of animation tokens currently held.
    public var activeAnimations: Int { animations }

    /// Ask for one more frame.
    public func requestFrame() {
        guard !requested else { return }
        requested = true
        wake()
    }

    /// Keep drawing every refresh until the token is ended (or released).
    public func beginAnimation() -> AnimationToken {
        animations += 1
        wake()
        return AnimationToken(scheduler: self)
    }

    /// Called by the platform runner just before it updates and draws a frame.
    /// Requests made while drawing that frame schedule the next one.
    public func frameWillRender() {
        requested = false
        frameCount += 1
    }

    fileprivate func endAnimation() {
        animations -= 1
    }

    private func wake() {
        guard !isPaused else { return }
        onWake?()
        parent?.wake()
    }
}

private struct WeakScheduler {
    weak var scheduler: FrameScheduler?
}

/// Keeps frames coming while held. Call `end()` when the animation finishes;
/// releasing the token ends it too.
@MainActor
public final class AnimationToken {
    private weak var scheduler: FrameScheduler?
    public private(set) var isActive = true

    fileprivate init(scheduler: FrameScheduler) {
        self.scheduler = scheduler
    }

    public func end() {
        guard isActive else { return }
        isActive = false
        scheduler?.endAnimation()
    }

    isolated deinit {
        end()
    }
}
