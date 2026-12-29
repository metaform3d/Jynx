import Jynx
import Observation

/// Three short lines for a grip, and an X to delete.
public struct PlainListLook: ListLook {
    public init() {}

    public func drawGrip(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let y = bounds.y + bounds.height / 2
        for dy in [-4.0, 0, 4] {
            canvas.drawLine(x0: bounds.x + 4, y0: y + dy, x1: bounds.x + 16, y1: y + dy, color: color(state), lineWidth: 1.5)
        }
    }

    public func drawDelete(_ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let x = bounds.maxX - 10, y = bounds.y + bounds.height / 2, r = 4.5
        canvas.drawLine(x0: x - r, y0: y - r, x1: x + r, y1: y + r, color: color(state), lineWidth: 1.5)
        canvas.drawLine(x0: x - r, y0: y + r, x1: x + r, y1: y - r, color: color(state), lineWidth: 1.5)
    }

    private func color(_ state: ControlState) -> Color {
        state.dimmed(state.isPressed ? state.style[ListStyle.self].pressedMark : state.style[ListStyle.self].mark)
    }
}

/// Works out what a drag in a list does. Positions are down the list, and `rows` where the rows are.
enum ListDrag {
    /// How near the edge of what shows the list the pointer scrolls it.
    static let edge = 40.0
    /// How far to the side of that it can be and still drop the row. Above and below there is no
    /// limit: it is easy to go too far there while scrolling.
    static let slack = 40.0
    /// Points per second, with the pointer at the edge or outside.
    static let topSpeed = 600.0

    /// The gap between rows nearest `y`: 0 is before the first row, and `rows.count` after the last.
    static func gap(at y: Double, rows: [Rect]) -> Int {
        rows.firstIndex { y < $0.y + $0.height / 2 } ?? rows.count
    }

    /// The index in the new order of the row at `index` if it is dropped in `gap`. Nil if it stays.
    static func target(from index: Int, gap: Int) -> Int? {
        let target = gap > index ? gap - 1 : gap
        return target == index ? nil : target
    }

    /// The middle of a gap.
    static func y(ofGap gap: Int, rows: [Rect]) -> Double {
        guard let first = rows.first, let last = rows.last else { return 0 }
        if gap <= 0 { return first.y }
        return gap >= rows.count ? last.maxY : (rows[gap - 1].maxY + rows[gap].y) / 2
    }

    /// Points per second to scroll with the pointer at `y`, in what shows `area` of the list: faster
    /// nearer the edge, and only on the way there from `start`. So a row near the edge can be picked up.
    static func speed(at y: Double, from start: Double, area: Range<Double>) -> Double {
        let edge = min(edge, (area.upperBound - area.lowerBound) / 4)
        guard edge > 0 else { return 0 }
        let below = (y - (area.upperBound - edge)) / edge, above = (area.lowerBound + edge - y) / edge
        if below > 0, y > start + 4 { return min(below, 1) * topSpeed }
        if above > 0, y < start - 4 { return -min(above, 1) * topSpeed }
        return 0
    }
}

/// The layer behind a list's rows: draws the grips and delete marks beside them, and asks the
/// list for the changes. It takes the pointer only there.
///
/// While a row is dragged by its grip, only a line shows where it would go. The list is asked to move it
/// when it is let go, unless that is to the side of the list. Near the top or bottom of what scrolls the
/// list, or beyond, it scrolls.
@Observable @MainActor
final class ListLayer<List: ListModel>: PlaceableLayer, CachedDrawing {
    let cache = DrawCache()
    var placement: any LayerPlacement = FillPlacement()
    private var width = 0.0
    private var height = 0.0
    /// As of the last layout.
    private var rows: [(item: List.Item, rect: Rect)] = []
    private var dragged: List.Item?
    /// The gap between rows where it would go. Nil if the pointer is to the side.
    private var gap: Int?
    /// Where the pointer is, and was when the drag began, in the coordinates of the layout: the rows
    /// may scroll under it.
    @ObservationIgnored private var pointer = (x: 0.0, y: 0.0)
    @ObservationIgnored private var startY = 0.0
    /// Points per second, while the drag scrolls the list.
    @ObservationIgnored private var speed = 0.0
    @ObservationIgnored private var scrolling: AnimationToken?
    private var deleting: List.Item?
    private var click = ClickTracker()
    @ObservationIgnored private let context: LayerContext<List>
    @ObservationIgnored private let look: any ListLook

    init(_ context: LayerContext<List>, look: any ListLook) {
        self.context = context
        self.look = look
    }

    private var list: List { context.model }

    func placed(size: Size, children: [Rect]) {
        width = size.width
        height = size.height
        rows = zip(list.uniqueItems, children).map { ($0, $1) }
        follow()  // the rows may have moved
    }

    private func gripRect(_ row: Rect) -> Rect {
        let style = context.layoutStyle()
        return Rect(x: style.padding.left, y: row.y, width: style[ListStyle.self].gripWidth, height: row.height)
    }

    private func deleteRect(_ row: Rect) -> Rect {
        let style = context.layoutStyle(), own = style[ListStyle.self].deleteWidth
        return Rect(x: width - style.padding.right - own, y: row.y, width: own, height: row.height)
    }

    func hitTest(x: Double, y: Double) -> Bool {
        let behaviors = list.behaviors
        return rows.contains {
            behaviors.contains(.move) && gripRect($0.rect).contains(x: x, y: y)
                || behaviors.contains(.delete) && deleteRect($0.rect).contains(x: x, y: y)
        }
    }

    var usesDrags: Bool { dragged != nil }

    func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary:
            let behaviors = list.behaviors
            if behaviors.contains(.move) {
                dragged = rows.first { gripRect($0.rect).contains(x: p.x, y: p.y) }?.item
                point(at: p)
                startY = pointer.y
                follow()
            }
            if behaviors.contains(.delete) {
                deleting = rows.first { deleteRect($0.rect).contains(x: p.x, y: p.y) }?.item
            }
            trackDelete(event)
        case .pointerMove(let p):
            point(at: p)
            follow()
            trackDelete(event)
        case .pointerUp(let p) where p.button == .primary:
            trackDelete(event)
            point(at: p)
            follow()
            drop()
            deleting = nil
        case .pointerExit:
            click = ClickTracker()
            endDrag()
            deleting = nil
        case .pointerDown, .pointerUp:
            break
        default:
            return false
        }
        return true
    }

    /// The Delete key deletes the row of the control that has the keyboard.
    func handle(_ key: Key, fromChild index: Int) -> Bool {
        guard key == .delete, list.behaviors.contains(.delete), rows.indices.contains(index) else { return false }
        let item = rows[index].item
        if list.uniqueItems.contains(where: { $0 === item }) { list.delete(item) }  // else it's gone, but not laid out yet
        return true
    }

    private func trackDelete(_ event: InputEvent) {
        guard let item = deleting, let row = rows.first(where: { $0.item === item }) else { return }
        if click.handle(event, in: deleteRect(row.rect)) { list.delete(item) }
    }

    // MARK: Dragging a row

    private func point(at p: PointerEvent) {
        let place = context.place()
        pointer = (p.x + place.x, p.y + place.y)
    }

    /// Works out the gap, and whether to scroll, from where the pointer and the rows are.
    private func follow() {
        guard dragged != nil else { return }
        let place = context.place(), x = pointer.x - place.x, y = pointer.y - place.y
        var area = Rect(x: 0, y: 0, width: width, height: height)
        if let shown = context.scroll?.area {
            area = Rect(x: shown.x - place.x, y: shown.y - place.y, width: shown.width, height: shown.height)
        }
        let slack = ListDrag.slack
        let isInside = x >= area.x - slack && x <= area.maxX + slack
        // Beyond the edge it goes to the last place that shows, not to one out of sight.
        let new = isInside ? ListDrag.gap(at: min(max(y, area.y), area.maxY), rows: rows.map(\.rect)) : nil
        if new != gap { gap = new }
        speed = isInside && context.scroll != nil ? ListDrag.speed(at: y, from: startY - place.y, area: area.y..<area.maxY) : 0
        if speed == 0 { scrolling = nil } else if scrolling == nil { scrolling = context.app.frames.beginAnimation() }
    }

    func update(_ time: FrameTime) {
        // The next layout moves the rows, and calls `follow`.
        guard scrolling != nil, let scroll = context.scroll else { return }
        if !scroll.scroll(by: speed * min(time.delta, 0.05)) { scrolling = nil }
    }

    /// Where the dragged row would go in the new order. Nil if it stays where it is.
    private var target: Int? {
        guard let dragged, let gap, let index = rows.firstIndex(where: { $0.item === dragged }) else { return nil }
        return ListDrag.target(from: index, gap: gap)
    }

    private func drop() {
        // If the list has just changed, `rows` isn't what is there.
        if let dragged, let target, list.uniqueItems.elementsEqual(rows, by: { $0 === $1.item }) {
            list.move(dragged, to: target)
        }
        endDrag()
    }

    private func endDrag() {
        if dragged != nil { dragged = nil }
        if gap != nil { gap = nil }
        scrolling = nil
    }

    var overlay: OverlayLayer? {
        OverlayLayer { [weak self] target in self?.drawDrag(target) }
    }

    private func drawDrag(_ context: SharedDrawContext) {
        guard let dragged, let row = rows.first(where: { $0.item === dragged })?.rect else { return }
        let y = target == nil ? nil : gap.map { ListDrag.y(ofGap: $0, rows: rows.map(\.rect)) }
        look.drawDrag(self.context.state([.pressed]), of: row, to: y, in: context.bounds, on: context.canvas)
    }

    func draw(_ target: SharedDrawContext) {
        let behaviors = list.behaviors, canvas = target.canvas
        canvas.drawBox(context.style(), in: target.bounds)
        guard !behaviors.isEmpty else { return }
        for (item, rect) in rows {
            if behaviors.contains(.move) {
                look.drawGrip(context.state(dragged === item ? [.pressed] : []), in: gripRect(rect), on: canvas)
            }
            if behaviors.contains(.delete) {
                look.drawDelete(context.state(click.isPressed && deleting === item ? [.pressed] : []), in: deleteRect(rect), on: canvas)
            }
        }
    }
}

extension UIElement {
    /// A column with a row for each item of a list, described by an element for the type of item:
    ///
    ///     let row: UIElement<Task> = .hStack([.toggle(\.isDone), .text(\.title)])
    ///     ... .list(row, \.tasks)
    ///
    /// The list says how it can be edited: see `ListModel`. Its tags can set the gap between rows,
    /// which `.tag` after it can't: that goes on a box around it.
    public static func list<List: ListModel>(_ row: UIElement<List.Item>, _ path: KeyPath<Model, List>, _ tags: StyleTag..., gap: Double? = nil,
                                             look: any ListLook = PlainListLook()) -> UIElement {
        var rows = UIElement<List>(reading: { list, style in
            let behaviors = list.behaviors, space = style[ListStyle.self]
            return Inset(Stack(.vertical, gap: gap ?? style.gap.height, alignment: .stretch),
                  EdgeInsets(left: behaviors.contains(.move) ? space.gripWidth : 0,
                             right: behaviors.contains(.delete) ? space.deleteWidth : 0))
        }) { context in
            ListLayer(context, look: look)
        }
        rows.takesTags = true
        rows = rows.tagged(([.list] + tags).map { ($0, nil) })
        // The border keeps a row in place even if `row` hides itself, so rows match items.
        let row = UIElement<List.Item>(Border(.zero), [row])
        rows.readRows = { list, old in
            var rows: Junction.Rows = []
            for item in list.uniqueItems {
                let id = ObjectIdentifier(item)
                rows.append((id, old[id] ?? Junction(row, model: { item })))
            }
            return rows
        }
        return .layout(rows, path)
    }
}
