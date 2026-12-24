import Jynx
import Observation

/// Picks one of several values by its title. This layer draws the buttons and takes the
/// clicks; a row of padded texts does the layout. The arrow keys pick the next or previous one.
@Observable @MainActor
public final class ChoiceLayer<Model: AnyObject & Observable, Value: Equatable>: PlaceableLayer {
    public var placement = LayerPlacement.fill
    /// One per value, around its text and padding.
    private var buttons: [Rect] = []
    private var click = ClickTracker()
    private var pressed: Int?
    private var hovered: Int?
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let values: [Value]
    @ObservationIgnored private let selection: Binding<Value>
    @ObservationIgnored private let canvas: Canvas

    public init(_ context: LayerContext<Model>, _ values: [Value], selection: Binding<Value>) {
        self.context = context
        self.values = values
        self.selection = selection
        canvas = context.app.canvas
    }

    public var acceptsFocus: Bool { true }

    public func placed(size: Size, children: [Rect]) { buttons = children }

    public func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary: pressed = button(at: p)
        case .pointerMove(let p): hovered = button(at: p)
        case .pointerExit: hovered = nil
        case .keyDown(.arrowLeft): return step(by: -1)
        case .keyDown(.arrowRight): return step(by: 1)
        case .pointerDown, .pointerUp: break
        default: return false
        }
        if let pressed, click.handle(event, in: buttons[pressed]) { select(pressed) }
        return true
    }

    private func button(at p: PointerEvent) -> Int? { buttons.firstIndex { $0.contains(x: p.x, y: p.y) } }

    private func step(by change: Int) -> Bool {
        guard !values.isEmpty else { return false }
        let index = values.firstIndex(of: selection.get()).map { $0 + change } ?? 0
        select(min(max(0, index), values.count - 1))
        return true
    }

    private func select(_ index: Int) {
        if values[index] != selection.get() { selection.set(values[index]) }
    }

    private func fill(_ r: Rect, _ color: Color) {
        canvas.fillRoundedRect(x: r.x, y: r.y, width: r.width, height: r.height, radius: context.theme().cornerRadius, color: color)
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.draw(frame, in: geometry) { bounds in
            let theme = context.theme(), selected = selection.get()
            fill(bounds, context.state().dimmed(theme.control))
            for (i, r) in buttons.enumerated() {
                let state = context.state(isPressed: click.isPressed && pressed == i, isHovered: hovered == i)
                if values[i] == selected {
                    fill(r, state.shaded(theme.accent))
                } else if state.isPressed || state.isHovered {
                    fill(r, state.shaded(theme.control))
                }
            }
        }
    }
}

extension UIElement {
    /// A row of titles, of which the one for the current value is marked:
    ///
    ///     .choice([("Small", 10), ("Large", 20)], selection: \.fontSize)
    public static func choice<Value: Equatable>(_ options: [(title: String, value: Value)],
                                                selection: ReferenceWritableKeyPath<Model, Value>) -> UIElement {
        let titles = options.map { option in
            let flow = TextFlow(option.title), value = option.value
            return UIElement(flow) { context in
                let selected = context.value(selection)
                return TextLayer(context.app, { flow }, color: {
                    context.state().dimmed(selected() == value ? context.theme().onAccent : context.theme().text)
                })
            }.padding(horizontal: 12, vertical: 6)
        }
        return UIElement(Stack(.horizontal, gap: 0), titles) { context in
            ChoiceLayer(context, options.map(\.value), selection: context.binding(selection))
        }
    }
}
