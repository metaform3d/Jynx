import Jynx
import JynxUI
import Observation

/// Values for the style sheet that only the ring has.
struct RingStyle: StyleValues {
    var track: Color
    var bar = Color.success
    var lineWidth = 4.0

    init(_ theme: Theme) { track = theme.mutedText.opacity(0.3) }
}

/// A ring filled by a fraction, 0...1: custom drawing as an element of the app's own.
@Observable @MainActor
final class ProgressRingLayer<Model: AnyObject & Observable>: PlaceableLayer, CachedDrawing {
    let cache = DrawCache()
    var placement: any LayerPlacement = FillPlacement()
    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let fraction: @MainActor () -> Double

    init(_ context: LayerContext<Model>, fraction: @escaping @MainActor () -> Double) {
        self.context = context
        self.fraction = fraction
    }

    func draw(_ target: SharedDrawContext) {
        let style = context.style(), ring = style[RingStyle.self]
        let x = target.bounds.width / 2, y = target.bounds.height / 2, radius = min(x, y) - ring.lineWidth
        target.canvas.strokeCircle(x: x, y: y, radius: radius, color: style.dimmed(ring.track), lineWidth: ring.lineWidth)
        let fraction = fraction()
        guard fraction > 0 else { return }
        var arc = Path()
        arc.arc(centerX: x, centerY: y, radius: radius, start: -.pi / 2, end: -.pi / 2 + 2 * .pi * fraction)
        target.canvas.stroke(arc, color: style.dimmed(ring.bar), lineWidth: ring.lineWidth)
    }
}

extension UIElement {
    static func progressRing(_ fraction: KeyPath<Model, Double>) -> UIElement {
        UIElement(.progressRing) { ProgressRingLayer($0, fraction: $0.value(fraction)) }
    }
}
