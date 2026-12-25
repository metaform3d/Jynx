import Jynx2D
import JynxCore
import JynxGPU
import JynxUI

/// A JynxUI node tree as a layer of an app: add it with `context.addLayer(_:)` and it gets
/// input, lays out, and draws itself, scaling points to pixels.
///
///     init(context: AppContext) {
///         context.addLayer(UILayer(context: context) {
///             VStack { Label("Hello"); Button("OK") { ... } }.padding(16)
///         })
///     }
///
/// `AppView` nodes in the tree show other apps inside the UI.
///
/// `placement` puts the UI in part of the app (a side panel, a corner). The nodes are laid out
/// in its rect, in points from the rect's top-left corner: the placement's `origin` and `scale`
/// don't change them (`zoom` does).
@MainActor
public final class UILayer: Layer, PassDrawing {
    public let root: UIRoot
    public let canvas: Canvas
    public let context: AppContext
    /// Extra magnification on top of the display scale (1 = normal). Read during drawing,
    /// so it can come from `@Observable` state.
    public var zoom: @MainActor () -> Double = { 1 }
    /// The smallest scale the UI may shrink to when its content doesn't fit (1, the default,
    /// never shrinks): with 0.8, content that fits at 0.85 is drawn at 0.85, and content that
    /// would need 0.7 is drawn at 0.8 and clipped. On top of `zoom`. See `UIRoot.autoScale`.
    public var autoScale: Double {
        get { root.autoScale }
        set { root.autoScale = newValue }
    }
    /// The theme, read during drawing: `ui.theme = { model.dark ? .dark : .light }` follows
    /// `@Observable` state.
    public var theme: @MainActor () -> Theme
    /// Opaque (the default): fills the area with the theme's background, hiding what's below,
    /// and takes every pointer event in it. Otherwise an overlay: only nodes that are
    /// interactive or have a background or border catch the pointer; elsewhere it passes
    /// through to what's below.
    public var isOpaque: Bool
    /// Where the UI is: the app's whole area by default. See `LayerPlacement`.
    public var placement: LayerPlacement { didSet { context.frames.requestFrame() } }
    /// Where the UI is in the app's stack of layers (see `Layer.zIndex`): 0, over the app, by default.
    public var zIndex = 0.0 { didSet { context.frames.requestFrame() } }
    /// Cut drawing at the layer's rect (on by default), so nodes laid out past it don't show.
    public var clipsToRect = true { didSet { context.frames.requestFrame() } }
    private var time: FrameTime?
    /// `AppView`s drawn last frame, to pause when they stop being shown.
    private var shownViews: [ObjectIdentifier: WeakAppView] = [:]

    /// Several top-level nodes are put in a `VStack`.
    public init(context: AppContext, theme: Theme = .light, opaque: Bool = true, placement: LayerPlacement = .fill,
                @NodeBuilder content: () -> [Node]) {
        let nodes = content()
        root = UIRoot(theme: theme, content: nodes.count == 1 ? nodes[0] : VStack(children: nodes))
        canvas = Canvas(gpu: context.gpu)
        self.context = context
        self.theme = { theme }
        isOpaque = opaque
        self.placement = placement
        root.onNeedsFrame = { [frames = context.frames] in frames.requestFrame() }
        root.dismissModal = { [weak self, weak context] result in
            // Close the top modal if this UI is it, or is inside it (in a GroupLayer).
            guard let self, let context, let top = context.router.modals.last,
                  top === self || (top as? LayerContainer)?.holds(self) == true else { return false }
            context.dismissModalLayer(result)
            return true
        }
    }

    /// Points to pixels.
    public var scale: Double { max(0.25, context.displayScale * zoom()) }

    public func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool {
        guard !isOpaque else { return true }
        let p = geometry.toPixels(x: x, y: y)
        return root.blocksPointer(x: p.x - geometry.rect.x, y: p.y - geometry.rect.y)
    }

    public func hitTest(x: Double, y: Double) -> Bool { hitTest(x: x, y: y, in: geometry) }

    /// Takes keys and text for its focused control (and Tab, to move between controls).
    public var acceptsFocus: Bool { true }

    public func handle(_ event: InputEvent, in g: LayerGeometry) -> Bool {
        // The stack gives events in the placement's coordinates; the nodes want pixels from the rect's corner.
        root.handle(g.toPixels(event).converted(originX: g.rect.x, originY: g.rect.y), scale: scale)
    }

    public func handle(_ event: InputEvent) -> Bool { handle(event, in: geometry) }

    public func textInputArea(in g: LayerGeometry) -> Rect? {
        guard let f = root.textInputFrame else { return nil }
        let s = scale
        return Rect(x: g.rect.x + f.x * s, y: g.rect.y + f.y * s, width: f.width * s, height: f.height * s)
    }

    public func endTextInput() {
        if root.textInputFrame != nil { root.focus(nil) }
    }

    /// Looked up in the app, for calls that don't come with one (the stack's calls do).
    private var geometry: LayerGeometry {
        context.geometry(of: self)
            ?? LayerGeometry(rect: Rect(x: 0, y: 0, width: Double(context.width), height: Double(context.height)))
    }

    public func update(_ time: FrameTime) {
        self.time = time
    }

    public func draw(_ target: PassDrawContext) {
        let frame = target.frame, geometry = target.geometry
        let theme = theme()
        if theme != root.theme { root.theme = theme }  // relayouts and redraws everything
        let s = scale
        let rect = geometry.rect
        root.layout(width: rect.width / s, height: rect.height / s)
        renderAppViews(frame, scale: s * root.fitScale)
        // Covering the whole frame, an opaque UI can clear it; otherwise it fills only its rect.
        let fillsFrame = rect == Rect(x: 0, y: 0, width: Double(frame.width), height: Double(frame.height))
        frame.renderPass(clear: isOpaque && fillsFrame ? root.theme.background : nil) { pass in
            canvas.withState {
                canvas.translate(x: rect.x, y: rect.y)
                if isOpaque && !fillsFrame {
                    canvas.fillRect(x: 0, y: 0, width: rect.width, height: rect.height, color: root.theme.background)
                }
                root.draw(canvas, scale: s)
            }
            canvas.render(in: pass)
        }
    }

    /// Embedded apps draw into their own targets first; the canvas then draws those like images.
    private func renderAppViews(_ frame: GPUFrame, scale: Double) {
        var shown: [ObjectIdentifier: WeakAppView] = [:]
        root.forEachVisibleNode { node in
            guard let view = node as? AppView else { return }
            shown[ObjectIdentifier(view)] = WeakAppView(view: view)
            if let time { view.renderIfNeeded(in: frame, scale: scale, time: time) }
        }
        for (id, entry) in shownViews where shown[id] == nil { entry.view?.pause() }
        shownViews = shown
    }
}

private struct WeakAppView {
    weak var view: AppView?
}
