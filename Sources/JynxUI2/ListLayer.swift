import Jynx
import Observation

/// How the parts of a list around its rows look. Conform to it for a different graphical style.
@MainActor
public protocol ListLook {
    /// Width of the space for the grips, left of the rows.
    var gripWidth: Double { get }
    /// Width of the space for the delete marks, right of the rows.
    var deleteWidth: Double { get }
    func drawGrip(isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas)
    func drawDelete(isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas)
}

/// Three short lines for a grip, and an X to delete.
public struct PlainListLook: ListLook {
    public var color = Color(hex: 0x9CA3AF)
    public var pressedColor = Color.white
    public var gripWidth = 26.0
    public var deleteWidth = 26.0

    public init() {}

    public func drawGrip(isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas) {
        let y = bounds.y + bounds.height / 2
        for dy in [-4.0, 0, 4] {
            canvas.drawLine(x0: bounds.x + 4, y0: y + dy, x1: bounds.x + 16, y1: y + dy, color: color(isPressed, isEnabled), lineWidth: 1.5)
        }
    }

    public func drawDelete(isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas) {
        let x = bounds.maxX - 10, y = bounds.y + bounds.height / 2, r = 4.5
        canvas.drawLine(x0: x - r, y0: y - r, x1: x + r, y1: y + r, color: color(isPressed, isEnabled), lineWidth: 1.5)
        canvas.drawLine(x0: x - r, y0: y + r, x1: x + r, y1: y - r, color: color(isPressed, isEnabled), lineWidth: 1.5)
    }

    private func color(_ isPressed: Bool, _ isEnabled: Bool) -> Color {
        (isPressed ? pressedColor : color).opacity(isEnabled ? 1 : 0.4)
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
final class ListLayer<List: ListModel>: PlaceableLayer {
    var placement = LayerPlacement.fill
    private var width = 0.0
    /// As of the last layout.
    private var rows: [(item: List.Item, rect: Rect)] = []
    private var dragged: List.Item?
    private var deleting: List.Item?
    private var click = ClickTracker()
    @ObservationIgnored private let context: LayerContext<List>
    @ObservationIgnored private let look: any ListLook
    @ObservationIgnored private let canvas: Canvas

    init(_ context: LayerContext<List>, look: any ListLook) {
        self.context = context
        self.look = look
        canvas = Canvas(gpu: context.app.gpu)
    }

    private var list: List { context.model }

    func placed(size: Size, children: [Rect]) {
        width = size.width
        rows = zip(list.uniqueItems, children).map { ($0, $1) }
    }

    private func gripRect(_ row: Rect) -> Rect {
        Rect(x: 0, y: row.y, width: look.gripWidth, height: row.height)
    }

    private func deleteRect(_ row: Rect) -> Rect {
        Rect(x: width - look.deleteWidth, y: row.y, width: look.deleteWidth, height: row.height)
    }

    func hitTest(x: Double, y: Double) -> Bool {
        let behaviors = list.behaviors
        return rows.contains {
            behaviors.contains(.move) && gripRect($0.rect).contains(x: x, y: y)
                || behaviors.contains(.delete) && deleteRect($0.rect).contains(x: x, y: y)
        }
    }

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

    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        let behaviors = list.behaviors, isEnabled = context.isEnabled()
        guard !behaviors.isEmpty else { return }
        canvas.draw(frame, in: geometry) { _ in
            for (item, rect) in rows {
                if behaviors.contains(.move) {
                    look.drawGrip(isPressed: dragged === item, isEnabled: isEnabled, in: gripRect(rect), on: canvas)
                }
                if behaviors.contains(.delete) {
                    look.drawDelete(isPressed: click.isPressed && deleting === item, isEnabled: isEnabled, in: deleteRect(rect), on: canvas)
                }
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
    /// The list says how it can be edited: see `ListModel`.
    public static func list<List: ListModel>(_ row: UIElement<List.Item>, _ path: KeyPath<Model, List>, gap: Double = 8,
                                             look: any ListLook = PlainListLook()) -> UIElement {
        var rows = UIElement<List>(sizedBy: \.behaviors, { behaviors in
            Inset(Stack(.vertical, gap: gap, alignment: .stretch),
                  EdgeInsets(left: behaviors.contains(.move) ? look.gripWidth : 0,
                             right: behaviors.contains(.delete) ? look.deleteWidth : 0))
        }) { context in
            ListLayer(context, look: look)
        }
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
