import Jynx
import JynxUI2
import Observation

/// Picks one of several titles. A custom control, using only JynxUI2's public API: this layer
/// draws the buttons and takes the clicks; a row of padded texts does the layout.
@Observable @MainActor
final class ChoiceLayer<Model: AnyObject & Observable>: PlaceableLayer {
    var placement = LayerPlacement.fill
    /// One per title, around its text and padding.
    private var buttons: [Rect] = []
    private var click = ClickTracker()
    private var pressed: Int?
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let selection: Binding<Int>
    @ObservationIgnored private let canvas: Canvas

    init(_ context: LayerContext<Model>, selection: Binding<Int>) {
        self.context = context
        self.selection = selection
        canvas = Canvas(gpu: context.app.gpu)
    }

    func placed(size: Size, children: [Rect]) { buttons = children }

    func handle(_ event: InputEvent) -> Bool {
        if case .pointerDown(let p) = event, p.button == .primary {
            pressed = buttons.firstIndex { $0.contains(x: p.x, y: p.y) }
        }
        guard let index = pressed else { return false }
        if click.handle(event, in: buttons[index]) { selection.set(index) }
        return true
    }

    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.draw(frame, in: geometry) { bounds in
            let theme = context.theme()
            canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height,
                                   radius: theme.cornerRadius, color: theme.control)
            for (i, r) in buttons.enumerated() {
                let state = context.state(isPressed: click.isPressed && pressed == i)
                guard state.isPressed || selection.get() == i else { continue }
                canvas.fillRoundedRect(x: r.x, y: r.y, width: r.width, height: r.height,
                                       radius: theme.cornerRadius, color: state.shaded(theme.accent))
            }
        }
    }
}

extension UIElement {
    static func choice(_ titles: [String], selection: ReferenceWritableKeyPath<Model, Int>) -> UIElement {
        UIElement(Stack(.horizontal, gap: 0), titles.map { .text($0).padding(horizontal: 12, vertical: 6) }) { context in
            ChoiceLayer(context, selection: context.binding(selection))
        }
    }
}
