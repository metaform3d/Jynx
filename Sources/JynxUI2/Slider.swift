import Jynx
import Observation

/// A layer that picks a number in a range, by clicking or dragging along a track, or with
/// the arrow keys.
@Observable @MainActor
public final class SliderLayer<Model: AnyObject & Observable>: PlaceableLayer {
    public var placement = LayerPlacement.fill
    private var isPressed = false
    private var isHovered = false
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let value: Binding<Double>
    @ObservationIgnored private let range: ClosedRange<Double>
    @ObservationIgnored private let step: Double?
    @ObservationIgnored private let canvas: Canvas
    @ObservationIgnored private let radius = 8.0

    public init(_ context: LayerContext<Model>, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double?) {
        self.context = context
        self.value = value
        self.range = range
        self.step = step
        canvas = context.app.canvas
    }

    public var acceptsFocus: Bool { true }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary:
            isPressed = true
            set(x: p.x, in: geometry.bounds)
        case .pointerMove(let p):
            isHovered = true
            if isPressed { set(x: p.x, in: geometry.bounds) }
        case .pointerUp(let p) where p.button == .primary:
            isPressed = false
        case .pointerExit:
            isPressed = false
            isHovered = false
        case .keyDown(.arrowLeft), .keyDown(.arrowDown):
            set(value.get() - keyStep)
        case .keyDown(.arrowRight), .keyDown(.arrowUp):
            set(value.get() + keyStep)
        case .pointerDown, .pointerUp:
            break
        default:
            return false
        }
        return true
    }

    private var keyStep: Double { step ?? (range.upperBound - range.lowerBound) / 20 }

    private func set(x: Double, in bounds: Rect) {
        let length = bounds.width - 2 * radius
        guard length > 0 else { return }
        set(range.lowerBound + (x - radius) / length * (range.upperBound - range.lowerBound))
    }

    /// Sets the nearest value that is allowed.
    private func set(_ wanted: Double) {
        var new = min(max(wanted, range.lowerBound), range.upperBound) - range.lowerBound
        if let step, step > 0 { new = (new / step).rounded() * step }
        new = min(range.lowerBound + new, range.upperBound)
        if new != value.get() { value.set(new) }
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        let state = context.state(isPressed: isPressed, isHovered: isHovered), theme = state.theme
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? min(max((value.get() - range.lowerBound) / span, 0), 1) : 0
        canvas.draw(frame, in: geometry) { bounds in
            let length = bounds.width - 2 * radius, y = bounds.height / 2
            let x = radius + length * fraction
            canvas.fillRoundedRect(x: radius, y: y - 2, width: length, height: 4, radius: 2, color: theme.control.mixed(with: theme.text, 0.08))
            canvas.fillRoundedRect(x: radius, y: y - 2, width: x - radius, height: 4, radius: 2, color: state.dimmed(theme.accent))
            canvas.fillCircle(x: x, y: y, radius: radius, color: theme.surface)
            canvas.strokeCircle(x: x, y: y, radius: radius - 0.75, color: state.shaded(theme.accent), lineWidth: 1.5)
        }
    }
}

extension UIElement {
    /// A slider, as wide as there is room for. Values snap to multiples of `step` from the
    /// start of the range, if it is given.
    public static func slider(_ value: ReferenceWritableKeyPath<Model, Double>, in range: ClosedRange<Double> = 0...1,
                              step: Double? = nil) -> UIElement {
        UIElement(Box(width: Extent(min: 60, preferred: 160, stretch: Stretch()), height: Extent(min: 20))) { context in
            SliderLayer(context, context.binding(value), in: range, step: step)
        }
    }
}
