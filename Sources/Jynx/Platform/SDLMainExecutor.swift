// The main-actor executor for native builds.
//
// The SDL loop owns the main thread, so Swift's default main executor (the Dispatch main
// queue) would never get to run main-actor jobs: `Task { @MainActor in ... }` would hang.
// This executor queues those jobs instead and wakes the SDL loop, which runs them.
// It uses Swift 6.4's ExecutorFactory, still experimental SPI.
#if os(Linux)
@_spi(ExperimentalCustomExecutors) import _Concurrency
import CSDL3
import Synchronization

final class SDLMainExecutor: MainExecutor, Sendable {
    static let shared = SDLMainExecutor()

    private struct State {
        var jobs: [UnownedJob] = []
        var wakePending = false
        var wakeEventType: UInt32 = 0
    }
    private let state = Mutex(State())

    /// Call once SDL is initialised: from then on, new jobs wake a waiting SDL loop.
    func attach(wakeEventType: UInt32) {
        let pending = state.withLock { state in
            state.wakeEventType = wakeEventType
            return !state.jobs.isEmpty
        }
        if pending { wake() }
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let unowned = UnownedJob(job)
        let shouldWake = state.withLock { state in
            state.jobs.append(unowned)
            if state.wakePending || state.wakeEventType == 0 { return false }
            state.wakePending = true
            return true
        }
        if shouldWake { wake() }
    }

    /// Posts an SDL event so a loop blocked in SDL_WaitEvent wakes up. Safe from any thread.
    func wake() {
        let type = state.withLock { $0.wakeEventType }
        guard type != 0 else { return }
        var event = SDL_Event()
        event.type = type
        _ = SDL_PushEvent(&event)
    }

    /// Runs the queued main-actor jobs (and any they queue). Called by the SDL loop.
    func drain() {
        for _ in 0..<64 {  // bounded, so a job that keeps re-queueing can't stall the loop
            let jobs = state.withLock { state in
                state.wakePending = false
                defer { state.jobs.removeAll(keepingCapacity: true) }
                return state.jobs
            }
            if jobs.isEmpty { return }
            for job in jobs {
                job.runSynchronously(on: asUnownedSerialExecutor())
            }
        }
    }

    var isMainThread: Bool { SDL_IsMainThread() }

    func checkIsolated() {
        precondition(isMainThread, "expected to run on the main thread")
    }

    func isIsolatingCurrentContext() -> Bool? {
        isMainThread
    }

    // RunLoopExecutor: Jynx's SDL loop runs the main loop, so these only drain.
    func run() throws { drain() }
    func stop() {}
}

/// Main-actor jobs go to SDLMainExecutor; everything else keeps Swift's standard executor.
struct JynxExecutorFactory: ExecutorFactory {
    static var mainExecutor: any MainExecutor { SDLMainExecutor.shared }
    static var defaultExecutor: any TaskExecutor { PlatformExecutorFactory.defaultExecutor }
}

/// Must run before any task is created.
func installMainExecutor() {
    _createExecutors(factory: JynxExecutorFactory.self)
}
#endif
