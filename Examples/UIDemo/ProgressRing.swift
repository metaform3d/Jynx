import Jynx
import JynxUI2
import Observation

/// A ring filled by a fraction, 0...1: custom drawing as an element of the app's own.
@Observable @MainActor
final class ProgressRingLayer: PlaceableLayer {
    var placement = LayerPlacement.fill
    @ObservationIgnored private let fraction: @MainActor () -> Double
    @ObservationIgnored private let theme: @MainActor () -> Theme
    @ObservationIgnored private let canvas: Canvas

    init(_ app: AppContext, fraction: @escaping @MainActor () -> Double, theme: @escaping @MainActor () -> Theme) {
        canvas = Canvas(gpu: app.gpu)
        self.fraction = fraction
        self.theme = theme
    }

    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.draw(frame, in: geometry) { bounds in
            let x = bounds.width / 2, y = bounds.height / 2, radius = min(x, y) - 4
            canvas.strokeCircle(x: x, y: y, radius: radius, color: theme().mutedText.opacity(0.3), lineWidth: 4)
            let fraction = fraction()
            guard fraction > 0 else { return }
            var arc = Path()
            arc.arc(centerX: x, centerY: y, radius: radius, start: -.pi / 2, end: -.pi / 2 + 2 * .pi * fraction)
            canvas.stroke(arc, color: theme().success, lineWidth: 4)
        }
    }
}

extension UIElement {
    static func progressRing(_ fraction: KeyPath<Model, Double>, size: Double = 34) -> UIElement {
        UIElement(Box(width: Extent(min: size), height: Extent(min: size))) { context in
            ProgressRingLayer(context.app, fraction: context.value(fraction), theme: context.theme)
        }
    }
}

extension Theme {
    var success: Color { Color(hex: 0x29B36B) }
}
