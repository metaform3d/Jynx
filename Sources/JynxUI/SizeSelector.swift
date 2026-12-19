import Jynx2D
import JynxCore

/// Shows one of several layouts, picked by the space the node is given (not the window's
/// size, so it adapts inside a sidebar, a placed `UILayer` or an `AppView` too):
///
///     SizeSelector {
///         wideLayout()      // preferred: used when it fits
///         narrowLayout()    // otherwise
///     }
///
/// How the layout is picked:
/// - `.firstFit` (the default): the first option, in the order written, whose measured size
///   fits the space; the last one if none does. Put the roomiest layout first.
/// - `.minWidths([900, 600])`: option `i` when the width is at least `minWidths[i]` points,
///   the option after the last breakpoint otherwise.
/// - `.custom { size in ... }`: an index from the space, in points.
///
/// Sizes are in points, so HiDPI screens and `UILayer.zoom` don't move the breakpoints. A
/// layout pass re-picks as the space changes (window resized, phone rotated).
///
/// `hysteresis` (points) stops flickering at a boundary: moving to an earlier (roomier)
/// option needs that much spare width, while staying needs none. Switching can itself change
/// the space (a scroll bar appears, a sibling grows), so keep it above zero.
///
/// Each option is built once and kept, so its state (scroll position, caret...) survives
/// switching back and forth; data in `@Observable` models is shared anyway. Focus, hover and
/// presses in the option being hidden are dropped.
@MainActor
public final class SizeSelector: Node {
    public enum Rule {
        case firstFit
        case minWidths([Double])
        case custom(@MainActor (Size) -> Int)
    }

    public let options: [Node]
    public let rule: Rule
    public let hysteresis: Double
    /// The option shown (from the last layout).
    public private(set) var selection: Int
    /// Picks per space size, for this layout pass (stacks measure their children more than once).
    private var picks: [Size: Int] = [:]

    public init(_ rule: Rule = .firstFit, hysteresis: Double = 16, @NodeBuilder _ options: () -> [Node]) {
        var options = options()
        if options.isEmpty {
            clientAPIUsageError("SizeSelector needs at least one option; showing nothing")
            options = [Node()]
        }
        self.options = options
        self.rule = rule
        self.hysteresis = max(0, hysteresis)
        selection = 0
        super.init()
        setChildren([options[0]])
    }

    // MARK: Picking

    /// The option for `space` (the content area, in points), given what is shown now.
    public func pick(for space: Size) -> Int {
        if let known = picks[space] { return known }
        let result: Int
        switch rule {
        case .firstFit:
            result = firstFit(space)
        case .minWidths(let widths):
            result = Self.breakpointPick(width: space.width, minWidths: widths, current: selection,
                                         hysteresis: hysteresis, count: options.count)
        case .custom(let choose):
            result = min(max(choose(space), 0), options.count - 1)
        }
        picks[space] = result
        return result
    }

    /// Option `i` when `width >= minWidths[i]`, else the option after the last breakpoint.
    /// Moving to an earlier option than `current` needs `hysteresis` more width.
    static func breakpointPick(width: Double, minWidths: [Double], current: Int, hysteresis: Double, count: Int) -> Int {
        for (i, minWidth) in minWidths.prefix(count - 1).enumerated() {
            let needed = i < current ? minWidth + hysteresis : minWidth
            if width >= needed { return i }
        }
        return min(minWidths.count, count - 1)
    }

    private func firstFit(_ space: Size) -> Int {
        for (i, option) in options.enumerated().dropLast() {
            // A roomier option than the one shown must fit with `hysteresis` of width to spare.
            // (Not height: the node is usually placed exactly as tall as the option it measured.)
            let margin = i < selection ? hysteresis : 0
            let room = Size(width: max(0, space.width - margin), height: space.height)
            if Self.fits(option.measure(room), in: room) { return i }
        }
        return options.count - 1
    }

    /// Whether a measured size stays within the space (infinite space always fits).
    static func fits(_ size: Size, in space: Size) -> Bool {
        size.width <= space.width + 0.5 && size.height <= space.height + 0.5
    }

    // MARK: Node

    override public func prepare() {
        picks = [:]
        // Options not shown still need their state read and the theme, to be measured.
        for (i, option) in options.enumerated() where i != selection {
            option.root = root
            option.prepareTree()
        }
    }

    override public func measureContent(_ available: Size) -> Size {
        options[pick(for: available)].measure(available)
    }

    override public func layoutChildren(in bounds: Rect) {
        let choice = pick(for: Size(width: bounds.width, height: bounds.height))
        if choice != selection {
            let old = options[selection]
            selection = choice
            setChildren([options[choice]])  // drops focus, hover and presses in the old one
            old.root = root                 // still measured on later passes
        }
        super.layoutChildren(in: bounds)
    }
}

/// A place for a node that more than one layout shows: the same `node` can sit in a `Slot` in
/// each `SizeSelector` option, and the slot being laid out holds it. So a node with state that
/// must not be duplicated (an `AppView` running an app, a long list) moves between layouts
/// instead of being rebuilt. Give the slot the layout properties (`flex`, `frame`...) it
/// should have in each layout.
///
///     let map = AppView(MapApp.self, in: context)
///     SizeSelector {
///         HStack { Sidebar(); Slot(map).flex() }
///         VStack { Slot(map).frame(height: 240); Sidebar() }
///     }
///
/// Moving the node drops focus, hover and presses inside it.
@MainActor
public final class Slot: Node {
    public let node: Node

    public init(_ node: Node) {
        self.node = node
        super.init()
    }

    override public func prepare() {
        // The slot holding the node prepares it as its child; a free one is prepared here, to measure.
        guard node.parent == nil else { return }
        node.root = root
        node.prepareTree()
    }

    override public func measureContent(_ available: Size) -> Size {
        if node.root == nil { node.root = root }  // for its theme
        return node.measure(available)
    }

    override public func layoutChildren(in bounds: Rect) {
        if node.parent !== self {
            if let holder = node.parent { holder.setChildren(holder.children.filter { $0 !== node }) }
            setChildren([node])
        }
        super.layoutChildren(in: bounds)
    }
}
