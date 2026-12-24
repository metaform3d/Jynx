import Jynx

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

extension UIElement {
    public static func vStack(gap: Double = 8, alignment: Alignment = .start, _ children: [UIElement]) -> UIElement {
        UIElement(Stack(.vertical, gap: gap, alignment: alignment), children)
    }

    public static func hStack(gap: Double = 8, alignment: Alignment = .center, _ children: [UIElement]) -> UIElement {
        UIElement(Stack(.horizontal, gap: gap, alignment: alignment), children)
    }
}
