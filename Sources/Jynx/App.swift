@_exported import JynxCore
@_exported import JynxGPU
@_exported import Jynx2D
@_exported import JynxUI
import Observation

/// What an app gets from whatever runs it (the window, or an `AppView` in another app's UI):
/// the GPU, its frame scheduler, its size, and its layers.
@MainActor
public final class AppContext {
    public let gpu: GPUContext
    public let frames: FrameScheduler
    /// Pixels per logical point: 1 on ordinary screens, 2 on HiDPI ones (also follows browser
    /// zoom, and the zoom of a UI the app is embedded in). Positions in input events are pixels;
    /// divide by this for points.
    public internal(set) var displayScale: Double = 1
    /// The app's drawing area in pixels: the window, or the `AppView` it is embedded in.
    /// Use these (or `GPUFrame.width` / `height`) rather than `gpu.width`, which is the window's.
    public internal(set) var width: Int { didSet { syncRouterSize() } }
    public internal(set) var height: Int { didSet { syncRouterSize() } }

    let router = LayerRouter()

    init(gpu: GPUContext, frames: FrameScheduler, width: Int, height: Int) {
        self.gpu = gpu
        self.frames = frames
        self.width = width
        self.height = height
        syncRouterSize()
    }

    private func syncRouterSize() {
        router.appSize = Size(width: Double(width), height: Double(height))
    }

    /// The app's layers, bottom to top (by `zIndex`, then the order added). See `Layer` for
    /// how they are stacked and how input is routed to them.
    public var layers: [any Layer] { router.layers }

    /// Adds `layer` on top of the others with the same `zIndex` (0, over the app, by default).
    /// Can be called from the app's `init`.
    public func addLayer(_ layer: any Layer) {
        router.add(layer)
        frames.requestFrame()
    }

    public func removeLayer(_ layer: any Layer) {
        router.remove(layer)
        frames.requestFrame()
    }

    /// Where `layer` is now and how its coordinates map to the app's pixels (nil if it isn't
    /// one of this app's layers). Handy for converting between layers: go through app pixels.
    public func geometry(of layer: any Layer) -> LayerGeometry? {
        router.geometry(of: layer)
    }

    /// Gives keyboard focus to `layer`, or to the app itself when nil.
    public func focus(_ layer: (any Layer)?) {
        router.focus(layer)
    }

    /// Whether the app has keyboard focus (in the window, or as a focused `AppView`).
    public var isFocused: Bool { router.isActive }
}

/// What an app or game does: handle input, update, and draw, in an area of `context.width` x
/// `context.height` pixels with input in its own coordinates. It can't tell whether it fills
/// the window or is shown inside another app's UI by an `AppView`.
///
/// Frames: `config.frames` picks `.continuous` (every refresh) or `.onDemand`. On demand, a
/// frame is drawn when `@Observable` state read by `draw` changes, on `frames.requestFrame()`,
/// on resize, and while an animation token from `frames.beginAnimation()` is held.
/// Each frame runs `update` and then `draw`.
///
/// Layers added with `context.addLayer` (a `UILayer`, for example) get input, updates and
/// drawing automatically: the app doesn't pass anything on.
///
/// `App` adds the initializer the window uses. Conform to `AppContent` alone for something
/// made with other arguments and shown with `AppView(in: context) { Thing(context: $0, ...) }`.
@MainActor
public protocol AppContent {
    static var config: AppConfig { get }

    /// Input that no layer above the app used. Runs between frames. Return true if used:
    /// unused keys go on to whatever contains the app (in an `AppView`, Tab then moves
    /// focus out of it, for example).
    mutating func handle(_ event: InputEvent) -> Bool

    /// Advance animations or simulation. Runs at the start of each frame, before layers' updates.
    mutating func update(_ time: FrameTime)

    /// Record this frame's drawing: at `zIndex` 0, over layers with negative values (don't
    /// clear the frame if there are any) and under the rest. `@Observable` state read here is
    /// tracked: when it changes, another frame is drawn. An app whose layers draw everything
    /// can leave this out.
    func draw(_ frame: GPUFrame)
}

extension AppContent {
    public static var config: AppConfig { AppConfig() }
    public mutating func handle(_ event: InputEvent) -> Bool { false }
    public mutating func update(_ time: FrameTime) {}
    public func draw(_ frame: GPUFrame) {}
}

/// A Jynx app or game: mark the conforming type `@main` to run it in a window or page, or show
/// it inside another app's UI with `AppView(MyApp.self, in: context)`. See `AppContent`.
@MainActor
public protocol App: AppContent {
    /// Called once the window (or view) and GPU exist. Create pipelines, buffers and layers here.
    init(context: AppContext) throws
}

extension App {
    public static func main() {
        PlatformRunner.run(Self.self)
    }
}

/// An app plus its layers, as one `Layer`: what the window runs, and what an `AppView` embeds.
@MainActor
public final class AppLayer<A: AppContent>: Layer {
    public let context: AppContext
    /// The app's current state.
    public private(set) var app: A

    init(context: AppContext, make: (AppContext) throws -> A) throws {
        self.context = context
        app = try make(context)
        context.router.base = AppBase(owner: self)
    }

    public func handle(_ event: InputEvent) -> Bool {
        context.router.handle(event)
    }

    public func update(_ time: FrameTime) {
        app.update(time)
        for layer in context.layers { layer.update(time) }
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        let router = context.router
        let geometries = router.geometries()
        let outerClip = frame.clipRect
        defer { frame.clipRect = outerClip }
        for layer in router.all {
            if layer === router.base {
                frame.clipRect = outerClip
                app.draw(frame)
                continue
            }
            let layerGeometry = geometries[ObjectIdentifier(layer)] ?? LayerGeometry(rect: geometry.rect)
            if layer.clipsToRect {
                frame.clipRect = outerClip.map { layerGeometry.pixelRect.intersection($0) } ?? layerGeometry.pixelRect
            } else {
                frame.clipRect = outerClip
            }
            layer.draw(frame, in: layerGeometry)
        }
    }

    fileprivate func handleInApp(_ event: InputEvent) -> Bool {
        app.handle(event)
    }

    /// One frame: update, then draw into `frame` with observation tracking.
    func renderFrame(into frame: GPUFrame, time: FrameTime) {
        context.width = frame.width
        context.height = frame.height
        context.frames.frameWillRender()
        update(time)
        withObservationTracking {
            draw(frame, in: LayerGeometry(rect: Rect(x: 0, y: 0, width: Double(frame.width), height: Double(frame.height))))
        } onChange: { [frames = context.frames] in
            // Called by the first change to anything drawing read, on whichever thread made it.
            Task { @MainActor in frames.requestFrame() }
        }
        if !frame.hasContent {
            frame.renderPass(clear: Color(r: 0, g: 0, b: 0, a: 0)) { _ in }  // nothing drew: don't show stale pixels
        }
    }
}

/// The app itself, as the bottom layer of its own router.
@MainActor
private final class AppBase<A: AppContent>: Layer {
    unowned let owner: AppLayer<A>
    init(owner: AppLayer<A>) { self.owner = owner }
    var acceptsFocus: Bool { true }  // the app gets the keys no layer above it uses
    func handle(_ event: InputEvent) -> Bool { owner.handleInApp(event) }
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {}
}

/// Shared by the runners: one frame of the top-level app into the window.
@MainActor
func renderWindowFrame<A: App>(_ root: AppLayer<A>, time: FrameTime) -> Bool {
    let gpu = root.context.gpu
    guard let frame = gpu.beginFrame() else {
        root.context.frames.requestFrame()  // nothing to draw into yet (e.g. surface being resized): try again
        return false
    }
    root.renderFrame(into: frame, time: time)
    gpu.endFrame(frame)
    return true
}
