import Jynx
import Observation

/// A filled rectangle, with rounded corners if `radius` isn't 0.
@Observable @MainActor
public final class RoundedRectLayer: PlaceableLayer {
    public var placement = LayerPlacement.fill
    @ObservationIgnored private let canvas: Canvas
    @ObservationIgnored private let radius: Double
    @ObservationIgnored private let color: Color

    public init(context: AppContext, radius: Double, color: Color) {
        canvas = Canvas(gpu: context.gpu)
        self.radius = radius
        self.color = color
    }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.draw(frame, in: geometry) { bounds in
            canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height, radius: radius, color: color)
        }
    }
}

extension Canvas {
    /// Draws over what is in `frame`, in a layer's own coordinates; `body` gets the layer's bounds.
    @MainActor
    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry, _ body: (Rect) -> Void) {
        withState {
            transform = transform.concatenating(geometry.transform)
            body(geometry.bounds)
        }
        frame.renderPass(clear: nil) { render(in: $0) }
    }
}
