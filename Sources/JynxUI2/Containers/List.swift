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

/// Follows a drag up and down a list.
enum ListDrag {
    /// Where the row at `index` belongs with the pointer at `y`: it passes each neighbour
    /// whose middle the pointer has passed. `rows` are where the rows are now.
    static func target(from index: Int, y: Double, rows: [Rect]) -> Int {
        var target = index
        while target + 1 < rows.count, y > rows[target + 1].y + rows[target + 1].height / 2 { target += 1 }
        while target > 0, y < rows[target - 1].y + rows[target - 1].height / 2 { target -= 1 }
        return target
    }
}

/// The layer behind a list's rows: draws the grips and delete marks beside them, and asks the
/// list for the changes. It takes the pointer only there.
@Observable @MainActor
final class ListLayer<List: ListModel>: PlaceableLayer, CachedDrawing {
    let cache = DrawCache()
    var placement = LayerPlacement.fill
    private var width = 0.0
    /// As of the last layout.
    private var rows: [(item: List.Item, rect: Rect)] = []
    private var dragged: List.Item?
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
        rows = zip(list.uniqueItems, children).map { ($0, $1) }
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
            }
            if behaviors.contains(.delete) {
                deleting = rows.first { deleteRect($0.rect).contains(x: p.x, y: p.y) }?.item
            }
            trackDelete(event)
        case .pointerMove(let p):
            if let dragged { drag(dragged, to: p.y) }
            trackDelete(event)
        case .pointerUp(let p) where p.button == .primary:
            trackDelete(event)
            dragged = nil
            deleting = nil
        case .pointerExit:
            click = ClickTracker()
            dragged = nil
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

    private func drag(_ item: List.Item, to y: Double) {
        // After a change, wait for the layout: until then `rows` isn't where things are.
        guard list.uniqueItems.elementsEqual(rows, by: { $0 === $1.item }),
              let index = rows.firstIndex(where: { $0.item === item }) else { return }
        let target = ListDrag.target(from: index, y: y, rows: rows.map(\.rect))
        if target != index { list.move(item, to: target) }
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
