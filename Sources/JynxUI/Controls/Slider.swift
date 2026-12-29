import Jynx
import Observation

/// A layer that picks a number in a range, by clicking or dragging along a track, or with
/// the arrow keys.
@Observable @MainActor
public final class SliderLayer<Model: AnyObject & Observable>: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement: any LayerPlacement = FillPlacement()
    private var isPressed = false
    /// Where the slider was when it was pressed. A drag is measured there, since the value may move
    /// or resize the slider itself (a zoom, say), which would change the value again.
    @ObservationIgnored private var pressed = LayerGeometry(rect: .zero)
    private var isHovered = false
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let value: Binding<Double>
    @ObservationIgnored private let range: ClosedRange<Double>
    @ObservationIgnored private let step: Double?

    public init(_ context: LayerContext<Model>, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double?) {
        self.context = context
        self.value = value
        self.range = range
        self.step = step
    }

    public var acceptsFocus: Bool { true }
    public var usesDrags: Bool { true }
    public var states: [StyleTag] { isPressed ? [.pressed] : isHovered ? [.hovered] : [] }
    private var radius: Double { context.layoutStyle()[SliderStyle.self].knobDiameter / 2 }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary:
            isPressed = true
            pressed = geometry
            set(x: p.x, in: geometry.bounds)
        case .pointerMove(let p):
            isHovered = true
            if isPressed {
                let pixel = geometry.toPixels(x: p.x, y: p.y)
                set(x: pressed.toLocal(x: pixel.x, y: pixel.y).x, in: pressed.bounds)
            }
        case .pointerUp(let p) where p.button == .primary:
            isPressed = false
        case .pointerExit:
            isPressed = false
            isHovered = false
        case .keyDown(.arrowLeft, _), .keyDown(.arrowDown, _):
            set(value.get() - keyStep)
        case .keyDown(.arrowRight, _), .keyDown(.arrowUp, _):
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
        let radius = radius, length = bounds.width - 2 * radius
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

    public func draw(_ target: SharedDrawContext) {
        let style = context.style(states), values = style[SliderStyle.self], radius = radius
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? min(max((value.get() - range.lowerBound) / span, 0), 1) : 0
        let canvas = target.canvas, bounds = target.bounds
        let length = bounds.width - 2 * radius, y = bounds.height / 2
        let x = radius + length * fraction, height = values.trackHeight, line = values.knobOutline.width
        canvas.drawBox(style, in: bounds)
        canvas.fillRoundedRect(x: radius, y: y - height / 2, width: length, height: height, radius: height / 2, color: style.dimmed(values.track))
        canvas.fillRoundedRect(x: radius, y: y - height / 2, width: x - radius, height: height, radius: height / 2, color: style.dimmed(values.bar))
        canvas.fillCircle(x: x, y: y, radius: radius, color: values.knob)  // never see-through: the track is behind it
        canvas.strokeCircle(x: x, y: y, radius: radius - line / 2, color: style.shaded(values.knobOutline.color), lineWidth: line)
    }
}

extension UIElement {
    /// A slider, as wide as there is room for. Values snap to multiples of `step` from the
    /// start of the range, if it is given.
    public static func slider(_ value: ReferenceWritableKeyPath<Model, Double>, in range: ClosedRange<Double> = 0...1,
                              step: Double? = nil) -> UIElement {
        UIElement(.slider, Box(width: Extent(min: 60, preferred: 160, stretch: Stretch()), height: Extent(min: 0))) { context in
            SliderLayer(context, context.binding(value), in: range, step: step)
        }
    }
}
