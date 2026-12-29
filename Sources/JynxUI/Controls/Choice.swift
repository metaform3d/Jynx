import Jynx
import Observation

/// Picks one of several values by its title. This layer takes the clicks and draws what is
/// behind the options, each of which is an element that draws itself. The arrow keys pick the next or previous one.
@Observable @MainActor
public final class ChoiceLayer<Model: AnyObject & Observable, Value: Equatable>: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement: any LayerPlacement = FillPlacement()
    /// Where the options are.
    private var buttons: [Rect] = []
    private var click = ClickTracker()
    private var pressed: Int?
    private var hovered: Int?
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let values: [Value]
    @ObservationIgnored private let selection: Binding<Value>

    public init(_ context: LayerContext<Model>, _ values: [Value], selection: Binding<Value>) {
        self.context = context
        self.values = values
        self.selection = selection
    }

    public var acceptsFocus: Bool { true }

    public func placed(size: Size, children: [Rect]) { buttons = children }

    public func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary: pressed = button(at: p)
        case .pointerMove(let p): hovered = button(at: p)
        case .pointerExit: hovered = nil
        case .keyDown(.arrowLeft, _): return step(by: -1)
        case .keyDown(.arrowRight, _): return step(by: 1)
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

    public func states(ofChild index: Int) -> [StyleTag] {
        let isPressed = click.isPressed && pressed == index
        return (values[index] == selection.get() ? [.selected] : []) + (isPressed ? [.pressed] : hovered == index ? [.hovered] : [])
    }

    public func draw(_ target: SharedDrawContext) { target.canvas.drawBox(context.style(), in: target.bounds) }
}

extension UIElement {
    /// A row of titles, of which the one for the current value is marked:
    ///
    ///     .choice([("Small", 10), ("Large", 20)], selection: \.fontSize)
    public static func choice<Value: Equatable>(_ options: [(title: String, value: Value)],
                                                selection: ReferenceWritableKeyPath<Model, Value>) -> UIElement {
        let titles = options.map { option in
            UIElement(.option, Centered(), [.text(option.title)]) { context in
                BoxLayer(takesPointer: false) {
                    var style = context.style()
                    if style.fill == nil, style.shade > 0 {  // shades the choice behind it
                        style.fill = .black.opacity(style.shade)
                        style.shade = 0
                    }
                    return style
                }
            }
        }
        return UIElement(.choice, titles, styled: { Stack(.horizontal, gap: $0.gap.width) }) { context in
            ChoiceLayer(context, options.map(\.value), selection: context.binding(selection))
        }
    }
}
