import Jynx2D
import JynxCore
import JynxGPU

/// Another app, shown as a layer: any `App` (or `AppContent`), with its own layers, frame policy
/// and input. The app draws into a texture the size of the layer (in pixels) and gets events in
/// its own coordinates, so it can't tell it isn't filling a window.
///
///     let cube = AppView(SpinningCube.self, in: context)
///     ... .hStack([sidebar, .app(cube)])   // in a layout
///     context.addLayer(cube)               // or on its own, where its `placement` says
///
/// The app starts when it is first drawn. It gets the pointer while that is over it (or pressed),
/// and keys while it is focused; those it doesn't use go on to what it is in. Its frames are drawn
/// when it needs them (always, for `.continuous`), and not at all while it isn't shown.
@MainActor
public final class AppView: Layer, PassDrawing {
    /// Its place as a layer of its own. In a layout this isn't used.
    public var placement: any LayerPlacement = FillPlacement() { didSet { parent.frames.requestFrame() } }
    /// The layer whose rect it is placed in, if so. See `Layer.parentLayer`.
    public weak var parentLayer: (any Layer)? { didSet { parent.frames.requestFrame() } }
    /// The app's pixels per point. Nil: the same as those of the app it is in.
    public var displayScale: Double?

    private let parent: AppContext
    private let canvas: Canvas
    private var start: ((_ width: Int, _ height: Int, _ scale: Double) -> Void)?
    private var embedded: (any EmbeddedApp)?
    private var target: RenderTarget?
    private var time: FrameTime?
    private var clock = FrameClock()
    private var isFocused = false
    /// The parent's frame it was last drawn in, and where.
    private var shown: (frame: Int, rect: Rect)?
    /// Why the app couldn't start, if it couldn't.
    public private(set) var error: (any Error)?

    /// Shows a new `A`, made with `A(context:)`. `parent` is the context of the app that contains
    /// the view.
    public convenience init<A: App>(_ type: A.Type, in parent: AppContext) {
        self.init(in: parent) { try A(context: $0) }
    }

    /// Shows the app `make` returns: use it to hand the app shared state,
    /// `AppView(in: context) { try Viewer(context: $0, model: model) }`.
    public init<A: AppContent>(in parent: AppContext, make: @escaping @MainActor (AppContext) throws -> A) {
        self.parent = parent
        canvas = Canvas(gpu: parent.gpu)
        start = { [unowned self] width, height, scale in
            let frames = FrameScheduler(policy: A.config.frames, parent: parent.frames)
            let context = AppContext(gpu: parent.gpu, frames: frames, width: width, height: height)
            context.displayScale = scale
            if !isFocused { _ = context.router.handle(.focusLost) }
            do {
                embedded = try AppLayer(context: context, make: make)
            } catch {
                self.error = error
            }
        }
    }

    /// The embedded app's layer (nil until first drawn, or if it failed to start). Its `app`
    /// property is the app's state.
    public var layer: (any Layer)? { embedded }

    // MARK: Input

    public var acceptsFocus: Bool { true }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        switch event {
        case .focusGained: isFocused = true
        case .focusLost: isFocused = false
        default: break
        }
        return embedded?.handle(geometry.toPixels(event).converted(originX: geometry.rect.x, originY: geometry.rect.y)) ?? false
    }

    /// Where the app takes text, if it does: its own area, moved to where the view is.
    public func textInputArea(in geometry: LayerGeometry) -> Rect? {
        embedded?.context.router.textInputArea()?.moved(by: geometry.rect)
    }

    public func endTextInput() { embedded?.endTextInput() }

    public func textFields(in geometry: LayerGeometry) -> [RealTextField] {
        (embedded?.context.router.textFields() ?? []).map { field in
            var field = field
            field.area = field.area.moved(by: geometry.rect)
            field.visible = field.visible.moved(by: geometry.rect).intersection(geometry.rect)
            return field
        }
    }

    // MARK: Drawing

    public func update(_ time: FrameTime) { self.time = time }

    public func draw(_ context: PassDrawContext) {
        let rect = context.geometry.rect
        if let shown, shown.frame == parent.frames.frameCount, shown.rect != rect {
            clientAPIUsageError("an AppView is shown in two places at once; make one for each")
        }
        shown = (parent.frames.frameCount, rect)
        renderIfNeeded(in: context.frame, width: Int(rect.width), height: Int(rect.height))
        if let target {
            canvas.drawImage(target.color, x: rect.x, y: rect.y, width: Double(target.width), height: Double(target.height))
        } else if let error {
            let scale = displayScale ?? parent.displayScale
            canvas.withState {
                canvas.clip(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
                canvas.fillText("Couldn't start: \(error)", x: rect.x + 8 * scale, y: rect.y + 20 * scale, size: 13 * scale,
                                color: Color(hex: 0x808080))
            }
        }
        context.frame.renderPass(clear: nil) { canvas.render(in: $0) }
    }

    /// Draws the app's next frame into its target, if it needs one (or the size changed).
    private func renderIfNeeded(in frame: GPUFrame, width: Int, height: Int) {
        guard width > 0, height > 0, let time else { return }
        let scale = displayScale ?? parent.displayScale
        if let start {
            self.start = nil
            start(width, height, scale)
        }
        guard let embedded else { return }
        let context = embedded.context
        context.frames.shownInParent()
        var isChanged = false
        if target?.width != width || target?.height != height {
            target = parent.gpu.makeRenderTarget(width: width, height: height, label: "app view")
            isChanged = true
        }
        if context.displayScale != scale {
            context.displayScale = scale
            isChanged = true
        }
        guard isChanged || context.frames.needsFrame else { return }
        embedded.renderFrame(into: frame.offscreen(target!), time: clock.tick(now: time.elapsed, isContinuous: context.frames.isContinuing))
    }
}

extension AppView: FileDropRelay {
    package func fileDropSite(for drag: FileDrag, in geometry: LayerGeometry) -> FileDropSite? {
        let inApp = FileDrag(x: drag.x - geometry.rect.x, y: drag.y - geometry.rect.y, mimeTypes: drag.mimeTypes)
        return embedded?.context.router.fileDropSite(for: inApp)
    }
}

extension Rect {
    fileprivate func moved(by corner: Rect) -> Rect { Rect(x: x + corner.x, y: y + corner.y, width: width, height: height) }
}

/// What `AppView` needs from `AppLayer<A>`, without knowing `A`.
@MainActor
protocol EmbeddedApp: Layer {
    var context: AppContext { get }
    func renderFrame(into frame: GPUFrame, time: FrameTime)
}

extension AppLayer: EmbeddedApp {}
