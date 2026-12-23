import Jynx
import Observation

/// How a boolean control looks. Conform to it for a different graphical style.
@MainActor
public protocol BooleanLook {
    /// Draws the control filling `bounds`.
    func draw(isOn: Bool, isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas)
}

/// A layer that shows a Bool and flips it when clicked.
///
/// It works alone: it has no parent to tell and never causes a layout. It redraws when
/// something it read while drawing changes: the bound value (if that is in an `@Observable`
/// model), its own press state, or its placement.
@Observable @MainActor
public final class BooleanControl: PlaceableLayer {
    /// Where the control is. Set by whoever lays it out.
    public var placement: LayerPlacement
    private var click = ClickTracker()

    @ObservationIgnored private let value: Binding<Bool>
    @ObservationIgnored private let look: any BooleanLook
    @ObservationIgnored private let canvas: Canvas
    @ObservationIgnored private let isEnabled: @MainActor () -> Bool

    /// `canvas` can be shared by any number of controls.
    public init(_ value: Binding<Bool>, look: any BooleanLook, canvas: Canvas, isEnabled: @escaping @MainActor () -> Bool = { true },
                placement: LayerPlacement = .fill) {
        self.value = value
        self.look = look
        self.canvas = canvas
        self.isEnabled = isEnabled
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
        canvas.draw(frame, in: geometry) { bounds in
            look.draw(isOn: value.get(), isPressed: click.isPressed, isEnabled: isEnabled(), in: bounds, on: canvas)
        }
    }
}
