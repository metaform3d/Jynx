import Jynx2D
import JynxCore
import Observation

/// Lays children out in a row or column, flexbox-style: children get their measured size
/// along the axis, and those with `flex` share what is left over.
@MainActor
open class Stack: Node {
    public var axis: Axis { didSet { setNeedsLayout() } }
    public var spacing: Double { didSet { setNeedsLayout() } }
    public var alignment: Alignment { didSet { setNeedsLayout() } }
    public var justify: Justify { didSet { setNeedsLayout() } }

    public init(axis: Axis, spacing: Double = 8, alignment: Alignment = .stretch, justify: Justify = .start, children: [Node] = []) {
        self.axis = axis; self.spacing = spacing; self.alignment = alignment; self.justify = justify
        super.init()
        setChildren(children)
    }

    // Axis helpers: "main" runs along the stack, "cross" across it.
    private func main(_ s: Size) -> Double { axis == .vertical ? s.height : s.width }
    private func cross(_ s: Size) -> Double { axis == .vertical ? s.width : s.height }
    private func size(main: Double, cross: Double) -> Size {
        axis == .vertical ? Size(width: cross, height: main) : Size(width: main, height: cross)
    }

    /// Measures every visible child: fixed ones first, then flexible ones sharing the rest.
    private func measureChildren(_ available: Size) -> (items: [Node], sizes: [Size], fixedMain: Double, flexTotal: Double) {
        let items = children.filter { !$0.isHidden }
        var sizes = [Size](repeating: .zero, count: items.count)
        let availableMain = main(available), availableCross = cross(available)
        var used = spacing * Double(max(0, items.count - 1))
        var flexTotal = 0.0
        for (i, child) in items.enumerated() {
            if child.flex > 0 { flexTotal += child.flex; continue }
            sizes[i] = child.measure(size(main: max(0, availableMain - used), cross: availableCross))
            used += main(sizes[i])
        }
        let remaining = max(0, availableMain - used)
        for (i, child) in items.enumerated() where child.flex > 0 {
            let share = remaining.isFinite ? remaining * child.flex / flexTotal : .infinity
            sizes[i] = child.measure(size(main: share, cross: availableCross))
        }
        return (items, sizes, used, flexTotal)
    }

    override open func measureContent(_ available: Size) -> Size {
        let (items, sizes, fixedMain, flexTotal) = measureChildren(available)
        guard !items.isEmpty else { return .zero }
        let flexMain = zip(items, sizes).filter { $0.0.flex > 0 }.map { main($0.1) }.reduce(0, +)
        var total = fixedMain + flexMain
        if flexTotal > 0, main(available).isFinite { total = max(total, main(available)) }  // flexible: take it all
        return size(main: total, cross: sizes.map(cross).max() ?? 0)
    }

    override open func layoutChildren(in bounds: Rect) {
        let (items, sizes, fixedMain, flexTotal) = measureChildren(Size(width: bounds.width, height: bounds.height))
        guard !items.isEmpty else { return }
        let boundsMain = main(Size(width: bounds.width, height: bounds.height))
        let boundsCross = cross(Size(width: bounds.width, height: bounds.height))
        let remaining = max(0, boundsMain - fixedMain)
        let lengths = zip(items, sizes).map { child, s in
            child.flex > 0 && flexTotal > 0 ? remaining * child.flex / flexTotal : main(s)
        }
        let free = max(0, boundsMain - lengths.reduce(0, +) - spacing * Double(items.count - 1))
        var position: Double
        var gap = spacing
        switch flexTotal > 0 ? .start : justify {
        case .start: position = 0
        case .center: position = free / 2
        case .end: position = free
        case .spaceBetween:
            position = 0
            if items.count > 1 { gap += free / Double(items.count - 1) }
        }
        let originMain = axis == .vertical ? bounds.y : bounds.x
        let originCross = axis == .vertical ? bounds.x : bounds.y
        for (i, child) in items.enumerated() {
            let align = child.alignSelf ?? alignment
            let fixedCross = axis == .vertical ? child.width : child.height
            let measuredCross = min(cross(sizes[i]), boundsCross)
            let crossLength = align == .stretch && fixedCross == nil ? boundsCross : measuredCross
            let crossOffset: Double
            switch align {
            case .start, .stretch: crossOffset = 0
            case .center: crossOffset = (boundsCross - crossLength) / 2
            case .end: crossOffset = boundsCross - crossLength
            }
            let m = originMain + position, c = originCross + crossOffset
            child.place(axis == .vertical
                ? Rect(x: c, y: m, width: crossLength, height: lengths[i])
                : Rect(x: m, y: c, width: lengths[i], height: crossLength))
            position += lengths[i] + gap
        }
    }
}

/// A column. Children stretch to the column's width unless `alignment` says otherwise.
@MainActor
open class VStack: Stack {
    public init(spacing: Double = 8, alignment: Alignment = .stretch, justify: Justify = .start,
                @NodeBuilder _ content: () -> [Node]) {
        super.init(axis: .vertical, spacing: spacing, alignment: alignment, justify: justify, children: content())
    }

    public init(spacing: Double = 8, alignment: Alignment = .stretch, justify: Justify = .start, children: [Node]) {
        super.init(axis: .vertical, spacing: spacing, alignment: alignment, justify: justify, children: children)
    }
}

/// A row. Children are centred vertically unless `alignment` says otherwise.
@MainActor
open class HStack: Stack {
    public init(spacing: Double = 8, alignment: Alignment = .center, justify: Justify = .start,
                @NodeBuilder _ content: () -> [Node]) {
        super.init(axis: .horizontal, spacing: spacing, alignment: alignment, justify: justify, children: content())
    }

    public init(spacing: Double = 8, alignment: Alignment = .center, justify: Justify = .start, children: [Node]) {
        super.init(axis: .horizontal, spacing: spacing, alignment: alignment, justify: justify, children: children)
    }
}

/// Takes the leftover space in a stack.
@MainActor
public final class Spacer: Node {
    public init(minLength: Double = 0) {
        super.init()
        flex = 1
        minWidth = minLength
        minHeight = minLength
    }
}

/// A thin line across a stack: horizontal in a `VStack`, vertical in an `HStack`.
@MainActor
public final class Divider: Node {
    public var thickness: Double

    public init(thickness: Double = 1) {
        self.thickness = thickness
        super.init()
        alignSelf = .stretch
    }

    private var isVerticalLine: Bool { (parent as? Stack)?.axis == .horizontal }

    override public func measureContent(_ available: Size) -> Size {
        isVerticalLine ? Size(width: thickness, height: 0) : Size(width: 0, height: thickness)
    }

    override public func draw(in canvas: Canvas) {
        canvas.fillRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height, color: theme.divider)
    }
}

/// A stack with one child per item, kept in step with `items`. Children are matched to items
/// by `id`, so existing rows keep their state (focus, scroll position...) when the list
/// changes, and `content` runs only for new items.
///
/// `items` is re-read before each layout (and tracked), so it can read an `@Observable`
/// model directly. A row's content isn't rebuilt when its item changes: bind the row's
/// controls to the item (e.g. an `@Observable` class) so they update themselves.
@MainActor
public final class ForEach<Item, ID: Hashable>: Stack {
    private let items: @MainActor () -> [Item]
    private let id: KeyPath<Item, ID>
    private let content: @MainActor (Item) -> Node
    private var nodes: [ID: Node] = [:]
    private var order: [ID] = []

    public init(_ items: @escaping @MainActor () -> [Item], id: KeyPath<Item, ID>, axis: Axis = .vertical,
                spacing: Double = 8, alignment: Alignment? = nil, content: @escaping @MainActor (Item) -> Node) {
        self.items = items; self.id = id; self.content = content
        super.init(axis: axis, spacing: spacing, alignment: alignment ?? (axis == .vertical ? .stretch : .center))
    }

    override public func prepare() {
        let current = items()
        let ids = current.map { $0[keyPath: id] }
        guard ids != order else { return }
        var newNodes: [ID: Node] = [:]
        var list: [Node] = []
        for (item, itemID) in zip(current, ids) where newNodes[itemID] == nil {  // duplicates: first one wins
            let node = nodes[itemID] ?? content(item)
            newNodes[itemID] = node
            list.append(node)
        }
        nodes = newNodes
        order = ids
        setChildren(list)
    }
}

/// A stack whose children are rebuilt whenever `@Observable` state read by `content` changes.
/// Rebuilt children start fresh (they lose focus and other state); prefer `ForEach`,
/// `hidden(when:)` or bound controls when those fit.
@MainActor
public final class Dynamic: Stack {
    private let content: @MainActor () -> [Node]
    private var isStale = true

    public init(axis: Axis = .vertical, spacing: Double = 8, @NodeBuilder _ content: @escaping @MainActor () -> [Node]) {
        self.content = content
        super.init(axis: axis, spacing: spacing, alignment: axis == .vertical ? .stretch : .center)
    }

    override public func prepare() {
        guard isStale else { return }
        isStale = false
        let nodes = withObservationTracking { content() } onChange: { [weak self] in
            Task { @MainActor in
                self?.isStale = true
                self?.setNeedsLayout()
            }
        }
        setChildren(nodes)
    }
}

/// A vertically scrolling viewport (mouse wheel or touchpad). Its content is measured at
/// full height and clipped to the frame.
@MainActor
open class ScrollView: Node {
    /// How far the content is scrolled, in points.
    public private(set) var offset = 0.0
    private var contentHeight = 0.0
    private var maxOffset: Double { max(0, contentHeight - frame.inset(by: padding).height) }

    /// Several children are put in a `VStack`.
    override public init(@NodeBuilder _ content: () -> [Node]) {
        super.init()
        let nodes = content()
        setChildren(nodes.count == 1 ? nodes : [VStack(children: nodes)])
    }

    override open func measureContent(_ available: Size) -> Size {
        guard let content = children.first else { return .zero }
        let s = content.measure(Size(width: available.width, height: .infinity))
        return Size(width: s.width, height: min(s.height, available.height))
    }

    override open func layoutChildren(in bounds: Rect) {
        guard let content = children.first else { return }
        contentHeight = content.measure(Size(width: bounds.width, height: .infinity)).height
        offset = min(max(offset, 0), max(0, contentHeight - bounds.height))
        content.place(Rect(x: bounds.x, y: bounds.y - offset, width: bounds.width, height: contentHeight))
    }

    override open func drawChildren(_ canvas: Canvas) {
        canvas.withState {
            canvas.clip(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            super.drawChildren(canvas)
        }
        // Scroll indicator.
        let bounds = frame.inset(by: padding)
        guard maxOffset > 0, bounds.height > 0 else { return }
        let thumb = max(24, bounds.height * bounds.height / contentHeight)
        let y = bounds.y + (bounds.height - thumb) * offset / maxOffset
        canvas.fillRoundedRect(x: frame.maxX - 6, y: y, width: 4, height: thumb, radius: 2, color: theme.mutedText.opacity(0.45))
    }

    override open func scroll(dx: Double, dy: Double) -> Bool {
        guard maxOffset > 0 else { return false }
        scroll(to: offset + dy)
        return true
    }

    /// Scrolls just enough to show `node` (a descendant), if it is outside the viewport.
    public func scrollIntoView(_ node: Node, margin: Double = 8) {
        guard let content = children.first else { return }
        let viewport = frame.inset(by: padding)
        let top = node.frame.y - content.frame.y  // position within the content (frames may predate `offset`)
        let bottom = top + node.frame.height
        if top - margin < offset {
            scroll(to: top - margin)
        } else if bottom + margin > offset + viewport.height {
            scroll(to: min(top - margin, bottom + margin - viewport.height))
        }
    }

    /// Scrolls so the content's `y` (points from its top) is at the top of the viewport.
    public func scroll(to y: Double) {
        let clamped = min(max(y, 0), maxOffset)
        if clamped != offset {
            offset = clamped
            setNeedsLayout()
        }
    }
}
