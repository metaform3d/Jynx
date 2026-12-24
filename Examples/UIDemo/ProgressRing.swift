import Jynx
import JynxUI2
import Observation

/// A ring filled by a fraction, 0...1: custom drawing as an element of the app's own.
@Observable @MainActor
final class ProgressRingLayer: PlaceableLayer, CachedDrawing {
    let cache = DrawCache()
    var placement = LayerPlacement.fill
    @ObservationIgnored private let fraction: @MainActor () -> Double
    @ObservationIgnored private let theme: @MainActor () -> Theme

    init(fraction: @escaping @MainActor () -> Double, theme: @escaping @MainActor () -> Theme) {
        self.fraction = fraction
        self.theme = theme
    }

    func draw(_ target: SharedDrawContext) {
        let x = target.bounds.width / 2, y = target.bounds.height / 2, radius = min(x, y) - 4
        target.canvas.strokeCircle(x: x, y: y, radius: radius, color: theme().mutedText.opacity(0.3), lineWidth: 4)
        let fraction = fraction()
        guard fraction > 0 else { return }
        var arc = Path()
        arc.arc(centerX: x, centerY: y, radius: radius, start: -.pi / 2, end: -.pi / 2 + 2 * .pi * fraction)
        target.canvas.stroke(arc, color: theme().success, lineWidth: 4)
    }
}

extension UIElement {
    static func progressRing(_ fraction: KeyPath<Model, Double>, size: Double = 34) -> UIElement {
        UIElement(Box(width: Extent(min: size), height: Extent(min: size))) { context in
            ProgressRingLayer(fraction: context.value(fraction), theme: context.theme)
        }
    }
}

extension Theme {
    var success: Color { Color(hex: 0x29B36B) }
}
