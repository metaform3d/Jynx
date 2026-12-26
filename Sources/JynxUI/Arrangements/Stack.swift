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
    /// A column. Without `gap`, the style sheet says how much space is between its children.
    public static func vStack(gap: Double? = nil, alignment: Alignment = .start, _ children: [UIElement]) -> UIElement {
        UIElement(children) { Stack(.vertical, gap: gap ?? $0.gap.height, alignment: alignment) }
    }

    /// A row. Without `gap`, the style sheet says how much space is between its children.
    public static func hStack(gap: Double? = nil, alignment: Alignment = .center, _ children: [UIElement]) -> UIElement {
        UIElement(children) { Stack(.horizontal, gap: gap ?? $0.gap.width, alignment: alignment) }
    }

    /// A column that looks as the style sheet says for `tag`: `.vStack(.dialog, [...])`. For
    /// more tags, add `.tag(...)` after it.
    public static func vStack(_ tag: StyleTag, alignment: Alignment = .start, _ children: [UIElement]) -> UIElement {
        vStack(alignment: alignment, children).tag(tag)
    }

    /// A row that looks as the style sheet says for `tag`.
    public static func hStack(_ tag: StyleTag, alignment: Alignment = .center, _ children: [UIElement]) -> UIElement {
        hStack(alignment: alignment, children).tag(tag)
    }
}
