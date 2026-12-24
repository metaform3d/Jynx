import Jynx
import Observation

extension AppContext {
    /// Registers a layout as a modal, without showing it. It fills the app's area, so put
    /// what it shows in the middle with `centered()`:
    ///
    ///     context.addModalLayer("delete", Layout(model, .vStack([
    ///         .text("Delete everything?"),
    ///         .hStack([.dismiss(.cancel), .dismiss(.ok)]),
    ///     ]).padding(20).background(\.surface, cornerRadius: 12).centered()))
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
        layer = layout.layer(in: app)
        arrange = { layout.arrange(filling: app) }
        focus = layout.focus
    }

    var acceptsFocus: Bool { true }  // for Escape

    func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        let isUsed = layer.handle(event, in: geometry)
        switch event {
        case .focusLost where !app.isShownAsModal(self):
            focus.reset()
        case .keyDown(.escape) where !isUsed:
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
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) { layer.draw(frame, in: geometry) }
    func textInputArea(in geometry: LayerGeometry) -> Rect? { layer.textInputArea(in: geometry) }
}

/// A round button face: a check mark for `.ok`, an X for any other result.
public struct DismissFace<Model: AnyObject & Observable>: ButtonFace {
    public var result: ModalResult
    public var diameter: Double

    public init(_ result: ModalResult, diameter: Double = 30) {
        self.result = result
        self.diameter = diameter
    }

    public var width: Extent { Extent(min: diameter) }
    public var height: Extent { Extent(min: diameter) }

    public func draw(_ model: Model, _ state: ControlState, in bounds: Rect, on canvas: Canvas) {
        let theme = state.theme, isOK = result == .ok
        let x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2, r = diameter / 2
        canvas.fillCircle(x: x, y: y, radius: r, color: state.shaded(isOK ? theme.accent : theme.control))
        var mark = Path()
        if isOK {
            let s = r * 0.42
            mark.move(to: x - s, y + s * 0.05)
            mark.line(to: x - s * 0.3, y + s * 0.72)
            mark.line(to: x + s, y - s * 0.62)
        } else {
            canvas.strokeCircle(x: x, y: y, radius: r - 0.5, color: state.dimmed(theme.border), lineWidth: 1)
            let s = r * 0.34
            mark.move(to: x - s, y - s); mark.line(to: x + s, y + s)
            mark.move(to: x + s, y - s); mark.line(to: x - s, y + s)
        }
        canvas.stroke(mark, color: state.dimmed(isOK ? theme.onAccent : theme.text), lineWidth: max(1.5, r * 0.14), cap: .square)
    }
}

extension UIElement {
    /// A round button that closes the modal it is in: a check mark for `.ok`, an X otherwise.
    /// What happens then is up to whoever showed the modal. Hold it back until a form is
    /// valid with `.enable(\.isValid)`.
    public static func dismiss(_ result: ModalResult) -> UIElement {
        let face = DismissFace<Model>(result)
        return UIElement(Box(width: face.width, height: face.height)) { context in
            ButtonLayer(context, face: face) { _ in context.app.dismissModalLayer(result) }
        }
    }

    /// The same as an ordinary button with a title.
    public static func dismiss(_ title: String, _ result: ModalResult, look: any ButtonLook = .filled) -> UIElement {
        UIElement(Border(look.padding), [.text(title, color: look.titleColor)]) { context in
            ButtonLayer(context, look: look) { _ in context.app.dismissModalLayer(result) }
        }
    }
}
