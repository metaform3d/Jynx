import Jynx

/// Another arrangement, with space around it.
public struct Inset<Inside: Arrangement>: Arrangement {
    public var inside: Inside
    public var insets: EdgeInsets

    public init(_ inside: Inside, _ insets: EdgeInsets) {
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

/// Its children in the middle, however much space it is given. Unlike `centered()`, it asks for no
/// more than they need.
struct Centered: Arrangement {
    func width(children: [Extent]) -> Extent { children.overlaid }
    func placeX(in width: Double, children: [Extent]) -> [Segment] { children.align(in: width, .center) }
    func height(at width: Double, children: [Extent]) -> Extent { children.overlaid }
    func placeY(in height: Double, children: [Extent]) -> [Segment] { children.align(in: height, .center) }
}

extension UIElement {
    public func padding(_ insets: EdgeInsets) -> UIElement { UIElement(Border(insets), [self]) }
    public func padding(_ all: Double) -> UIElement { padding(EdgeInsets(all: all)) }
    public func padding(horizontal: Double = 0, vertical: Double = 0) -> UIElement {
        padding(EdgeInsets(horizontal: horizontal, vertical: vertical))
    }
}
