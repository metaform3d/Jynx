import Jynx2D
import JynxCore
import JynxGPU
import JynxUI

/// A UI node showing another app: any `App` (or `AppContent`), with its own layers, frame
/// policy and input. The app draws into a texture the size of the node (in pixels) and gets
/// events in its own coordinates, so it can't tell it isn't filling a window.
///
///     HStack {
///         Sidebar()
///         AppView(SpinningCube.self, in: context).flex()
///     }
///
/// The app starts when the view is first drawn. It gets the pointer while it is under it (or
/// pressed), and keys while the view is focused (click it, or Tab to it); keys it doesn't use
/// go on to the UI. Its frames are drawn when it needs them (always, for `.continuous`), and
/// not at all while the view is hidden or out of the tree. Its size comes from the layout:
/// give it `flex()` or a `frame(...)`.
@MainActor
public final class AppView: Node {
    private let gpu: GPUContext
    private let parentFrames: FrameScheduler
    private var start: ((_ width: Int, _ height: Int, _ scale: Double) -> Void)?
    private var embedded: (any EmbeddedApp)?
    private var target: RenderTarget?
    private var clock = FrameClock()
    /// Why the app couldn't start, if it couldn't.
    public private(set) var error: (any Error)?

    /// Shows a new `A`, made with `A(context:)`. `parent` is the context of the app whose UI
    /// contains the view.
    public convenience init<A: App>(_ type: A.Type, in parent: AppContext) {
        self.init(in: parent) { try A(context: $0) }
    }

    /// Shows the app `make` returns: use it to hand the app shared state,
    /// `AppView(in: context) { try Viewer(context: $0, model: model) }`.
    public init<A: AppContent>(in parent: AppContext, make: @escaping @MainActor (AppContext) throws -> A) {
        gpu = parent.gpu
        parentFrames = parent.frames
        super.init()
        start = { [unowned self] width, height, scale in
            let frames = FrameScheduler(policy: A.config.frames, parent: parentFrames)
            let context = AppContext(gpu: gpu, frames: frames, width: width, height: height)
            context.displayScale = scale
            if !isFocused { _ = context.router.handle(.focusLost) }
            do {
                embedded = try AppLayer(context: context, make: make)
            } catch {
                self.error = error
                frames.isPaused = true
            }
        }
    }

    /// The embedded app's layer (nil until first drawn, or if it failed to start). Its `app`
    /// property is the app's state.
    public var layer: (any Layer)? { embedded }

    override public var isInteractive: Bool { true }
    override public var acceptsFocus: Bool { true }

    /// With no size from the layout: 320 x 240 points.
    override public func measureContent(_ available: Size) -> Size {
        Size(width: min(available.width, 320), height: min(available.height, 240))
    }

    override public func handle(_ event: InputEvent) -> Bool {
        guard let embedded else { return false }
        return embedded.handle(event.converted(originX: 0, originY: 0, scale: root?.scale ?? 1))
    }

    /// Where the embedded app takes text, if it does: its area, converted to points.
    override public var textInputFrame: Rect? {
        guard let embedded else { return nil }
        let s = root?.scale ?? 1
        let px = pixelRect(scale: s)
        let inner = LayerGeometry(rect: Rect(x: 0, y: 0, width: Double(px.width), height: Double(px.height)))
        guard let area = embedded.textInputArea(in: inner) else { return nil }
        return Rect(x: Double(px.x) / s + area.x / s, y: Double(px.y) / s + area.y / s,
                    width: area.width / s, height: area.height / s)
    }

    override public func focusChanged() {
        _ = embedded?.handle(isFocused ? .focusGained : .focusLost)
    }

    override public func draw(in canvas: Canvas) {
        let s = root?.scale ?? 1
        let px = pixelRect(scale: s)
        if let target {
            canvas.drawImage(target.color, x: Double(px.x) / s, y: Double(px.y) / s,
                             width: Double(target.width) / s, height: Double(target.height) / s)
        } else if let error {
            canvas.withState {
                canvas.clip(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
                canvas.fillText("Couldn't start: \(error)", x: frame.x + 8, y: frame.y + 20, size: 13, color: theme.mutedText)
            }
        }
    }

    /// The frame in whole pixels.
    private func pixelRect(scale s: Double) -> PixelRect {
        let x0 = (frame.x * s).rounded(), y0 = (frame.y * s).rounded()
        let x1 = (frame.maxX * s).rounded(), y1 = (frame.maxY * s).rounded()
        return PixelRect(x: Int(x0), y: Int(y0), width: Int(x1 - x0), height: Int(y1 - y0))
    }

    /// Draws the app's next frame into its target, if it needs one (or the size changed).
    func renderIfNeeded(in frame: GPUFrame, scale: Double, time: FrameTime) {
        let px = pixelRect(scale: scale)
        guard px.width > 0, px.height > 0 else { return }
        if let start {
            self.start = nil
            start(px.width, px.height, scale)
        }
        guard let embedded else { return }
        let context = embedded.context
        var changed = false
        if target?.width != px.width || target?.height != px.height {
            target = gpu.makeRenderTarget(width: px.width, height: px.height, label: "app view")
            changed = true
        }
        if context.displayScale != scale {
            context.displayScale = scale
            changed = true
        }
        context.frames.isPaused = false
        guard changed || context.frames.needsFrame else { return }
        embedded.renderFrame(into: frame.offscreen(target!), time: clock.tick(now: time.elapsed))
    }

    /// Not shown: the app's frame requests stop reaching the window until it is again.
    func pause() {
        embedded?.context.frames.isPaused = true
    }
}

/// What `AppView` needs from `AppLayer<A>`, without knowing `A`.
@MainActor
protocol EmbeddedApp: Layer {
    var context: AppContext { get }
    func renderFrame(into frame: GPUFrame, time: FrameTime)
}

extension AppLayer: EmbeddedApp {}
