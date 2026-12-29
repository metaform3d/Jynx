@_exported import JynxCore
@_exported import JynxGPU
@_exported import Jynx2D
@_exported import JynxAudio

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

    /// What layers that share render passes draw on.
    private(set) lazy var canvas = Canvas(gpu: gpu)

    let router = LayerRouter()
    let modals = ModalStack()
    /// Files dragged over the window. Only used in the top-level app: it finds the targets in embedded ones.
    private(set) lazy var fileDrops = FileDropTracker(router)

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
        if let name = modals.name(of: layer) {
            clientAPIUsageError("addLayer: the layer is the modal layer \"\(name)\"; it's shown by showModalLayer, "
                                + "and adding it as well would show it all the time")
            return
        }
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

    /// Sound output, shared by the whole process (the same `Audio` in an embedded app): play
    /// sounds and tones, and set groups' volumes. See `Audio`.
    public var audio: Audio { Audio.shared }

    /// Gives keyboard focus to `layer`, or to the app itself when nil.
    public func focus(_ layer: (any Layer)?) {
        router.focus(layer)
    }

    /// Whether the app has keyboard focus (in the window, or as a focused `AppView`).
    public var isFocused: Bool { router.isActive }

    /// For an app that edits text itself (not with a `TextField`): set to where the text is
    /// being typed, in the app's pixels, while it takes text, and back to nil after. On a phone
    /// or tablet the browser shows its on-screen keyboard meanwhile, and keeps the area in view.
    /// Layers report their own (see `Layer.textInputArea(in:)`); this is for the app itself.
    public var textInputArea: Rect?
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
/// Layers added with `context.addLayer` (a UI, for example) get input, updates and
/// drawing automatically: the app doesn't pass anything on.
///
/// Files can be dropped on it if it is also a `FileDropTarget`.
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

    /// Advance animations or simulation, by `time.step`. Runs at the start of each frame, before layers' updates.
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

/// The app's `FrameTime`, without the time it spends paused by `.onDemand` modals.
struct PausableTime {
    private var paused = 0.0
    private var isPaused = false

    /// A frame while the app is paused.
    mutating func pause(_ time: FrameTime) {
        paused += time.delta
        isPaused = true
    }

    /// A frame while it runs: the time to give it. All of the time since the last frame of a pause was paused too.
    mutating func run(_ time: FrameTime) -> FrameTime {
        var time = time
        if isPaused {
            isPaused = false
            paused += time.delta
            time.delta = 0
            time.isContinuous = false
        }
        time.elapsed -= paused
        return time
    }
}

/// An app plus its layers, as one `Layer`: what the window runs, and what an `AppView` embeds.
@MainActor
public final class AppLayer<A: AppContent>: Layer, PassDrawing {
    public let context: AppContext
    /// The app's current state.
    public private(set) var app: A
    private var pausableTime = PausableTime()
    /// As of the last frame: which glyphs the canvas had, and whether that changed.
    private var glyphGeneration = 0
    private var glyphsWereLost = false
    private lazy var backdrop = ModalBackdrop(gpu: context.gpu)
    /// True while the app's `handle` or `update` runs. What it calls can send it events
    /// (showing a modal sends `pointerExit` and `focusLost`): those wait in `deferred` until
    /// it returns, as calling it again inside itself would modify `app` twice at once.
    private var appIsBusy = false
    private var deferred: [InputEvent] = []

    init(context: AppContext, make: (AppContext) throws -> A) throws {
        self.context = context
        app = try make(context)
        context.router.base = AppBase(owner: self)
    }

    public func handle(_ event: InputEvent) -> Bool {
        context.router.handle(event)
    }

    public func update(_ time: FrameTime) {
        let router = context.router, modals = context.modals
        if modals.pausesApp {
            pausableTime.pause(time)
        } else {
            let appTime = pausableTime.run(time)
            withAppBusy { app.update(appTime) }
            for layer in router.normal where layer !== router.base { layer.update(appTime) }
        }
        modals.update(time)
        for layer in router.modals { layer.update(time) }
    }

    public func draw(_ target: PassDrawContext) {
        draw(target.frame)
    }

    private func draw(_ frame: GPUFrame) {
        let router = context.router, modals = context.modals
        let (geometries, layers) = context.frames.tracking { (router.geometries(), router.all) }
        let firstModal = layers.count - router.modals.count
        // The top modal that blurs: everything below it is drawn offscreen and blurred into the frame.
        if let blurring = modals.shown.lastIndex(where: { $0.options.contains(.blur) }), blurring < router.modals.count {
            let cut = firstModal + blurring
            let source = backdrop.sourceTarget(width: frame.width, height: frame.height)
            let behind = frame.offscreen(source)
            drawLayers(layers[..<cut], into: behind, geometries: geometries)
            backdrop.drawBlurred(source, into: frame, amount: modals.shown[blurring].appearance)
            drawLayers(layers[cut...], into: frame, geometries: geometries)
        } else {
            drawLayers(layers[...], into: frame, geometries: geometries)
        }
        // The glyphs were thrown away to make room, so text drawn before that is wrong. Draw
        // again, but not for ever if there are too many for one frame.
        let generation = context.canvas.glyphGeneration
        if generation != glyphGeneration, !glyphsWereLost { context.frames.requestFrame() }
        glyphsWereLost = generation != glyphGeneration
        glyphGeneration = generation
    }

    /// Draws `layers` in order, with a fade under each modal that has one.
    private func drawLayers(_ layers: ArraySlice<any Layer>, into frame: GPUFrame,
                            geometries: [ObjectIdentifier: LayerGeometry]) {
        let modals = context.modals
        let sequence = DrawSequence(frame, canvas: context.canvas, frames: context.frames)
        let parts = context.frames.tracking { context.router.parts(layers, geometries) }
        for (layer, part) in zip(layers, parts) {
            if let entry = modals.entry(for: layer), entry.options.contains(.fade) {
                sequence.finish()
                backdrop.dim(frame, color: modals.dimColor, amount: entry.appearance)
            }
            sequence.draw(part)
        }
        sequence.finish()
    }

    public func textInputArea(in geometry: LayerGeometry) -> Rect? {
        // The router works in the app's own pixels; `geometry` maps them to whatever holds the app.
        guard let area = context.router.textInputArea() else { return nil }
        let s = geometry.scale
        return Rect(x: geometry.originX + area.x / s, y: geometry.originY + area.y / s,
                    width: area.width / s, height: area.height / s)
    }

    public func endTextInput() { context.router.focused?.endTextInput() }

    fileprivate func drawApp(_ frame: GPUFrame) {
        app.draw(frame)
    }

    fileprivate func handleInApp(_ event: InputEvent) -> Bool {
        if appIsBusy {
            deferred.append(event)
            return false
        }
        return withAppBusy { app.handle(event) }
    }

    /// The app, if it is a `FileDropTarget` that takes `drag`.
    fileprivate func fileDropSite(for drag: FileDrag) -> FileDropSite? {
        guard let target = app as? any FileDropTarget, target.mightTake(drag) else { return nil }
        return FileDropSite(id: ObjectIdentifier(self), drag: drag) { [self] body in
            withAppBusy {
                guard var target = app as? any FileDropTarget else { return }
                body(&target)
                if let changed = target as? A { app = changed }
            }
        }
    }

    /// Runs `body` (a call into the app), then delivers events that arrived meanwhile.
    private func withAppBusy<R>(_ body: () -> R) -> R {
        appIsBusy = true
        let result = body()
        appIsBusy = false
        while !deferred.isEmpty {
            let event = deferred.removeFirst()
            appIsBusy = true
            _ = app.handle(event)
            appIsBusy = false
        }
        return result
    }

    /// One frame: update, then draw into `frame`. A change to what drawing read requests another.
    func renderFrame(into frame: GPUFrame, time: FrameTime) {
        context.width = frame.width
        context.height = frame.height
        context.frames.frameWillRender()
        update(time)
        draw(frame)
        if !frame.hasContent {
            frame.renderPass(clear: Color(r: 0, g: 0, b: 0, a: 0)) { _ in }  // nothing drew: don't show stale pixels
        }
        context.frames.frameDidRender()
    }
}

/// The app itself, as the bottom layer of its own router.
@MainActor
private final class AppBase<A: AppContent>: Layer, PassDrawing, FileDropRelay {
    unowned let owner: AppLayer<A>
    init(owner: AppLayer<A>) { self.owner = owner }
    var acceptsFocus: Bool { true }  // the app gets the keys no layer above it uses
    func handle(_ event: InputEvent) -> Bool { owner.handleInApp(event) }
    func draw(_ target: PassDrawContext) { owner.drawApp(target.frame) }
    func fileDropSite(for drag: FileDrag, in geometry: LayerGeometry) -> FileDropSite? { owner.fileDropSite(for: drag) }
    func textInputArea(in geometry: LayerGeometry) -> Rect? { owner.context.textInputArea }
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
