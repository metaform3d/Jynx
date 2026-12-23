import Jynx
import Observation

/// How far one live copy of a scrolling element is scrolled. Reading it is part of a layout,
/// so scrolling lays out again.
@Observable @MainActor
final class ScrollState {
    /// Points of the content above the top edge.
    var offset = 0.0
}

/// Shows part of its content, which has its full height, moved up by `offset`. It can shrink
/// to a little, and takes a column's slack.
struct ScrollArrangement: Arrangement {
    static let barSpace = 10.0
    var offset: Double

    func width(children: [Extent]) -> Extent { children.overlaid.grown(by: Self.barSpace) }
    func placeX(in width: Double, children: [Extent]) -> [Segment] { children.align(in: width - Self.barSpace, .stretch) }

    func height(at width: Double, children: [Extent]) -> Extent {
        let content = children.overlaid
        return Extent(min: min(content.min, 40), preferred: content.preferred, stretch: Stretch())
    }

    func placeY(in height: Double, children: [Extent]) -> [Segment] {
        children.map { child in
            Segment(start: -min(max(0, offset), max(0, child.preferred - height)), length: child.preferred)
        }
    }
}

/// The layer behind scrolling content: takes the wheel, and shows a bar.
@Observable @MainActor
final class ScrollLayer: PlaceableLayer {
    var placement = LayerPlacement.fill
    private var height = 0.0
    private var contentHeight = 0.0
    @ObservationIgnored private let state: ScrollState
    @ObservationIgnored private let theme: @MainActor () -> Theme
    @ObservationIgnored private let canvas: Canvas

    init(_ app: AppContext, _ state: ScrollState, theme: @escaping @MainActor () -> Theme) {
        self.state = state
        self.theme = theme
        canvas = Canvas(gpu: app.gpu)
    }

    private var maxOffset: Double { max(0, contentHeight - height) }

    func placed(size: Size, children: [Rect]) {
        height = size.height
        contentHeight = children.first?.height ?? 0
        scroll(to: state.offset)  // the content may have become shorter
    }

    private func scroll(to offset: Double) {
        let new = min(max(0, offset), maxOffset)
        if new != state.offset { state.offset = new }
    }

    func handle(_ event: InputEvent) -> Bool {
        guard case .scroll(let s) = event, maxOffset > 0 else { return false }
        scroll(to: state.offset + s.dy)
        return true
    }

    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        guard maxOffset > 0, height > 0 else { return }
        let length = max(24, height * height / contentHeight)
        let y = (height - length) * min(1, state.offset / maxOffset)
        canvas.draw(frame, in: geometry) { bounds in
            canvas.fillRoundedRect(x: bounds.maxX - 5, y: y, width: 4, height: length, radius: 2, color: theme().mutedText.opacity(0.45))
        }
    }
}

extension UIElement {
    /// Lets the element be taller than its space: the wheel scrolls it. In a column it takes
    /// the slack, and gives way first when there isn't enough room.
    public func scrolling() -> UIElement {
        var element = UIElement(Border(.zero), [self])
        element.isScrolling = true
        return element
    }
}
