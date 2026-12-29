import Jynx
import Observation

/// Draws the fill and outline of a tagged element's style, behind what is in it. The pointer
/// goes through it unless there is a fill.
@Observable @MainActor
final class BoxLayer: PlaceableLayer, CachedDrawing {
    let cache = DrawCache()
    var placement: any LayerPlacement = FillPlacement()
    @ObservationIgnored private let takesPointer: Bool
    @ObservationIgnored private let style: @MainActor () -> Style

    init(takesPointer: Bool = true, style: @escaping @MainActor () -> Style) {
        self.takesPointer = takesPointer
        self.style = style
    }

    func hitTest(x: Double, y: Double) -> Bool { takesPointer && style().fill != nil }

    func draw(_ target: SharedDrawContext) { target.canvas.drawBox(style(), in: target.bounds) }
}

extension SharedCanvas {
    /// Draws the fill and outline of a style, with its shade and opacity.
    public func drawBox(_ style: Style, in bounds: Rect) {
        if let fill = style.fill {
            fillRoundedRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height, radius: style.cornerRadius, color: style.shaded(fill))
        }
        if let outline = style.outline {
            let line = outline.width
            strokeRoundedRect(x: bounds.x + line / 2, y: bounds.y + line / 2, width: bounds.width - line, height: bounds.height - line,
                              radius: max(0, style.cornerRadius - line / 2), color: style.dimmed(outline.color), lineWidth: line)
        }
    }
}

extension UIElement {
    /// A thin line across a column: the tag `.divider`.
    public static func hDivider() -> UIElement {
        UIElement(.divider, Box(width: Extent(min: 0, stretch: Stretch()), height: Extent(min: 0))) { context in
            BoxLayer { context.style() }
        }
    }
}
