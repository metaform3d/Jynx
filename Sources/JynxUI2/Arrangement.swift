import Jynx

/// Where an element's children go, and how much space the element needs. It draws nothing.
///
/// The four methods are the four steps of a layout, in the order they run. Widths are settled
/// for the whole tree before any height is asked for, so a height can depend on the width.
@MainActor
public protocol Arrangement {
    /// 1. The width this needs, given what its children need.
    func width(children: [Extent]) -> Extent
    /// 2. Divides `width` among the children. The default gives each child all of it.
    func placeX(in width: Double, children: [Extent]) -> [Segment]
    /// 3. The height this needs at `width`, given what its children need at theirs.
    func height(at width: Double, children: [Extent]) -> Extent
    /// 4. Divides `height` among the children. The default gives each child all of it.
    func placeY(in height: Double, children: [Extent]) -> [Segment]
}

extension Arrangement {
    public func placeX(in width: Double, children: [Extent]) -> [Segment] { children.align(in: width, .stretch) }
    public func placeY(in height: Double, children: [Extent]) -> [Segment] { children.align(in: height, .stretch) }
}

/// Children in a row or a column.
public struct Stack: Arrangement {
    public var axis: Axis
    public var gap: Double
    /// Where children that don't stretch sit across the stack.
    public var alignment: Alignment

    public init(_ axis: Axis, gap: Double = 8, alignment: Alignment = .start) {
        self.axis = axis
        self.gap = gap
        self.alignment = alignment
    }

    public func width(children: [Extent]) -> Extent {
        axis == .horizontal ? children.stacked(gap: gap) : children.overlaid
    }

    public func placeX(in width: Double, children: [Extent]) -> [Segment] {
        axis == .horizontal ? children.divide(width, gap: gap) : children.align(in: width, alignment)
    }

    public func height(at width: Double, children: [Extent]) -> Extent {
        axis == .vertical ? children.stacked(gap: gap) : children.overlaid
    }

    public func placeY(in height: Double, children: [Extent]) -> [Segment] {
        axis == .vertical ? children.divide(height, gap: gap) : children.align(in: height, alignment)
    }
}

/// Another arrangement, with space around it.
public struct Inset: Arrangement {
    public var inside: any Arrangement
    public var insets: EdgeInsets

    public init(_ inside: any Arrangement, _ insets: EdgeInsets) {
        self.inside = inside
        self.insets = insets
    }

    public func width(children: [Extent]) -> Extent { inside.width(children: children).grown(by: insets.horizontal) }

    public func placeX(in width: Double, children: [Extent]) -> [Segment] {
        inside.placeX(in: width - insets.horizontal, children: children).map { Segment(start: $0.start + insets.left, length: $0.length) }
    }

    public func height(at width: Double, children: [Extent]) -> Extent {
        inside.height(at: width - insets.horizontal, children: children).grown(by: insets.vertical)
    }

    public func placeY(in height: Double, children: [Extent]) -> [Segment] {
        inside.placeY(in: height - insets.vertical, children: children).map { Segment(start: $0.start + insets.top, length: $0.length) }
    }
}

/// Space around its children, which fill the rest.
public struct Border: Arrangement {
    public var insets: EdgeInsets

    public init(_ insets: EdgeInsets) { self.insets = insets }

    public func width(children: [Extent]) -> Extent { children.overlaid.grown(by: insets.horizontal) }

    public func placeX(in width: Double, children: [Extent]) -> [Segment] {
        children.align(in: width - insets.horizontal, .stretch).map { Segment(start: $0.start + insets.left, length: $0.length) }
    }

    public func height(at width: Double, children: [Extent]) -> Extent { children.overlaid.grown(by: insets.vertical) }

    public func placeY(in height: Double, children: [Extent]) -> [Segment] {
        children.align(in: height - insets.vertical, .stretch).map { Segment(start: $0.start + insets.top, length: $0.length) }
    }
}

/// A size that depends on nothing else: a simple control, or a spacer.
public struct Box: Arrangement {
    public var width: Extent
    public var height: Extent

    public init(width: Extent, height: Extent) {
        self.width = width
        self.height = height
    }

    public func width(children: [Extent]) -> Extent { width }
    public func height(at width: Double, children: [Extent]) -> Extent { height }
}
