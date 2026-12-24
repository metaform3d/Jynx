import Jynx
import Observation

/// A filled rectangle, with rounded corners if `radius` isn't 0. With a `lineWidth` it is
/// only an outline, just inside its edges, and the pointer goes through it.
@Observable @MainActor
public final class RoundedRectLayer: PlaceableLayer {
    public var placement = LayerPlacement.fill
    @ObservationIgnored private let canvas: Canvas
    @ObservationIgnored private let radius: Double
    @ObservationIgnored private let lineWidth: Double?
    @ObservationIgnored private let color: @MainActor () -> Color

    public init(_ app: AppContext, radius: Double, lineWidth: Double? = nil, color: @escaping @MainActor () -> Color) {
        canvas = app.canvas
        self.radius = radius
        self.lineWidth = lineWidth
        self.color = color
    }

    public func hitTest(x: Double, y: Double) -> Bool { lineWidth == nil }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.draw(frame, in: geometry) { bounds in
            if let line = lineWidth {
                canvas.strokeRoundedRect(x: bounds.x + line / 2, y: bounds.y + line / 2, width: bounds.width - line, height: bounds.height - line,
                                         radius: max(0, radius - line / 2), color: color(), lineWidth: line)
            } else {
                canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height, radius: radius, color: color())
            }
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

extension UIElement {
    /// Draws a filled rectangle behind the element, in a colour of the theme.
    public func background(_ color: KeyPath<Theme, Color>, cornerRadius: Double = 0) -> UIElement {
        UIElement(Border(.zero), [self]) { context in
            RoundedRectLayer(context.app, radius: cornerRadius) { context.theme()[keyPath: color] }
        }
    }

    /// Draws an outline over the element, just inside its edges. It takes no space, so there
    /// should be some padding inside it.
    public func border(_ color: KeyPath<Theme, Color> = \.border, width: Double = 1, cornerRadius: Double = 0) -> UIElement {
        // Asks for no size of its own, and gets the element's.
        let line = UIElement(Box(width: Extent(min: 0), height: Extent(min: 0))) { context in
            RoundedRectLayer(context.app, radius: cornerRadius, lineWidth: width) { context.theme()[keyPath: color] }
        }
        return UIElement(Border(.zero), [self, line])
    }

    /// A rectangle of a fixed size. It is dimmed when disabled, as text is.
    public static func rectangle(_ color: KeyPath<Theme, Color>, width: Double, height: Double, cornerRadius: Double = 0) -> UIElement {
        UIElement(Box(width: Extent(min: width), height: Extent(min: height))) { context in
            RoundedRectLayer(context.app, radius: cornerRadius) { context.state().dimmed(context.theme()[keyPath: color]) }
        }
    }

    public static func circle(_ color: KeyPath<Theme, Color>, diameter: Double) -> UIElement {
        rectangle(color, width: diameter, height: diameter, cornerRadius: diameter / 2)
    }

    /// A thin line across a column.
    public static func hDivider(_ color: KeyPath<Theme, Color> = \.divider) -> UIElement {
        UIElement(Box(width: Extent(min: 0, stretch: Stretch()), height: Extent(min: 1))).background(color)
    }
}
