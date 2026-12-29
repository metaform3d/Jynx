import Jynx
import Observation

/// How far one live copy of a scrolling element is scrolled. Reading it is part of a layout,
/// so scrolling lays out again.
@Observable @MainActor
final class ScrollState {
    /// Points of the content above the top edge.
    var offset = 0.0
    /// What shows the content, where the last layout put it, and how far it can scroll.
    @ObservationIgnored var area = Rect.zero
    @ObservationIgnored var maxOffset = 0.0

    /// Returns false if it is at the end already.
    func scroll(by distance: Double) -> Bool {
        let new = min(max(0, offset + distance), maxOffset)
        guard new != offset else { return false }
        offset = new
        return true
    }
}

/// Shows part of its content, which has its full height, moved up by `offset`. It can shrink
/// to a little, and takes a column's slack.
struct ScrollArrangement: Arrangement {
    static let barSpace = 10.0
    /// Left between a control and the edge when scrolling to show it: room for its ring.
    static let margin = 8.0
    var offset: Double

    /// The offset nearest `old` that shows `part` of the content; its top, if there isn't room for it all.
    static func offset(showing part: Range<Double>, from old: Double, height: Double, contentHeight: Double) -> Double {
        let new = min(max(old, part.upperBound + margin - height), part.lowerBound - margin)
        return min(max(0, new), max(0, contentHeight - height))
    }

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
final class ScrollLayer: PlaceableLayer, CachedDrawing {
    let cache = DrawCache()
    var placement: any LayerPlacement = FillPlacement()
    private var height = 0.0
    private var contentHeight = 0.0
    @ObservationIgnored private let state: ScrollState
    @ObservationIgnored private let sheet: @MainActor () -> StyleSheet

    init(_ state: ScrollState, sheet: @escaping @MainActor () -> StyleSheet) {
        self.state = state
        self.sheet = sheet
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

    func draw(_ target: SharedDrawContext) {
        guard maxOffset > 0, height > 0 else { return }
        let length = max(24, height * height / contentHeight)
        let y = (height - length) * min(1, state.offset / maxOffset)
        let canvas = target.canvas, bounds = target.bounds
        let style = sheet().style([.scrollBar]), width = style.minSize.width
        canvas.drawBox(style, in: Rect(x: bounds.maxX - width - 1, y: y, width: width, height: length))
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
