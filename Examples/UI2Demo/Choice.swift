import Jynx
import JynxUI2
import Observation

/// Picks one of several titles. A custom control, using only JynxUI2's public API: this layer
/// draws the buttons and takes the clicks; a row of padded texts does the layout.
@Observable @MainActor
final class ChoiceLayer: PlaceableLayer {
    var placement = LayerPlacement.fill
    /// One per title, around its text and padding.
    private var buttons: [Rect] = []
    private var click = ClickTracker()
    private var pressed: Int?
    @ObservationIgnored private let selection: Binding<Int>
    @ObservationIgnored private let isEnabled: @MainActor () -> Bool
    @ObservationIgnored private let canvas: Canvas

    init(context: AppContext, selection: Binding<Int>, isEnabled: @escaping @MainActor () -> Bool) {
        canvas = Canvas(gpu: context.gpu)
        self.selection = selection
        self.isEnabled = isEnabled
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
        let isEnabled = isEnabled()
        canvas.draw(frame, in: geometry) { bounds in
            canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height,
                                   radius: 6, color: Color(hex: 0x374151))
            for (i, r) in buttons.enumerated() {
                let isPressed = click.isPressed && pressed == i
                guard isPressed || selection.get() == i else { continue }
                canvas.fillRoundedRect(x: r.x, y: r.y, width: r.width, height: r.height, radius: 6,
                                       color: Color(hex: isPressed ? 0x2A5FC4 : 0x3478F6, alpha: isEnabled ? 1 : 0.4))
            }
        }
    }
}

extension UIElement {
    static func choice(_ titles: [String], selection: ReferenceWritableKeyPath<Model, Int>) -> UIElement {
        UIElement(Stack(.horizontal, gap: 0), titles.map { .text($0).padding(horizontal: 12, vertical: 6) }) { context in
            ChoiceLayer(context: context.app, selection: context.binding(selection), isEnabled: context.isEnabled)
        }
    }
}
