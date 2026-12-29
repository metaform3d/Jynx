import Jynx

extension AppContext {
    /// Registers a layout as a modal, without showing it. It fills the app's area, so put
    /// what it shows in the middle with `centered()`:
    ///
    ///     context.addModalLayer("delete", Layout(model, style: sheet, .vStack(.dialog, [
    ///         .text("Delete everything?"),
    ///         .hStack([.dismiss(.cancel), .dismiss(.ok)]),
    ///     ]).centered()))
    ///     ...
    ///     context.showModalLayer("delete") { result in if result == .ok { model.clear() } }
    ///
    /// The app doesn't call `arrange` for it. Escape dismisses it as `.cancel`. The same layout
    /// is shown each time, following its model as always.
    public func addModalLayer<Model>(_ name: String, _ layout: Layout<Model>) {
        addModalLayer(name, ModalLayoutLayer(layout, in: self))
    }

    /// Registers a modal whose layout is made each time it is shown, for one with a different
    /// structure each time.
    public func addModalLayer<Model>(_ name: String, make: @escaping @MainActor () -> Layout<Model>) {
        addModalLayer(name) { [unowned self] in ModalLayoutLayer(make(), in: self) }
    }
}

/// Shows a layout as a modal layer.
@MainActor
final class ModalLayoutLayer: Layer {
    private let app: AppContext
    private let layer: LayoutLayer
    private let arrange: @MainActor () -> Void
    private let focus: KeyboardFocus

    init<Model>(_ layout: Layout<Model>, in app: AppContext) {
        self.app = app
        layer = layout.liveLayer(in: app)
        arrange = { layout.arrange(filling: app) }
        focus = layout.focus
    }

    var acceptsFocus: Bool { true }  // for Escape

    func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        let isUsed = layer.handle(event, in: geometry)
        switch event {
        case .focusLost where !app.isShownAsModal(self):
            focus.reset()
        case .keyDown(.escape, isRepeat: false) where !isUsed:
            app.dismissModalLayer(.cancel)
            return true
        default:
            break
        }
        return isUsed
    }

    func update(_ time: FrameTime) {
        arrange()
        layer.update(time)
    }

    func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool { layer.hitTest(x: x, y: y, in: geometry) }
    var drawing: DrawStrategy { layer.drawing }
    func textInputArea(in geometry: LayerGeometry) -> Rect? { layer.textInputArea(in: geometry) }
    func endTextInput() { layer.endTextInput() }
    func textFields(in geometry: LayerGeometry) -> [RealTextField] { layer.textFields(in: geometry) }
}

extension ModalLayoutLayer: FileDropRelay {
    func fileDropSite(for drag: FileDrag, in geometry: LayerGeometry) -> FileDropSite? {
        layer.fileDropSite(for: drag, in: geometry)
    }
}
