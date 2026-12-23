import Jynx
import Observation

/// How a boolean control looks. Conform to it for a different graphical style.
@MainActor
public protocol BooleanLook {
    /// Draws the control filling `bounds`.
    func draw(isOn: Bool, isPressed: Bool, in bounds: Rect, on canvas: Canvas)
}

/// A layer that shows a Bool and flips it when clicked.
///
/// It works alone: it has no parent to tell and never causes a layout. It redraws when
/// something it read while drawing changes: the bound value (if that is in an `@Observable`
/// model), its own press state, or its placement.
@Observable @MainActor
public final class BooleanControl: Layer {
    /// Where the control is. Set by whoever lays it out.
    public var placement: LayerPlacement
    private var click = ClickTracker()

    @ObservationIgnored private let value: Binding<Bool>
    @ObservationIgnored private let look: any BooleanLook
    @ObservationIgnored private let canvas: Canvas

    /// `canvas` can be shared by any number of controls.
    public init(_ value: Binding<Bool>, look: any BooleanLook, canvas: Canvas, placement: LayerPlacement = .fill) {
        self.value = value
        self.look = look
        self.canvas = canvas
        self.placement = placement
    }

    public func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        if click.handle(event, in: geometry.bounds) { value.set(!value.get()) }
        switch event {
        case .pointerDown, .pointerMove, .pointerUp: return true
        default: return false
        }
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.withState {
            canvas.transform = canvas.transform.concatenating(geometry.transform)
            look.draw(isOn: value.get(), isPressed: click.isPressed, in: geometry.bounds, on: canvas)
        }
        frame.renderPass(clear: nil) { canvas.render(in: $0) }
    }
}
