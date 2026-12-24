import Jynx

/// Children in rows and columns, in reading order. Each column is as wide as its widest
/// cell, and each row as high as its highest.
public struct GridArrangement: Arrangement {
    public var columns: Int
    /// All columns have the same width, and share all the width there is.
    public var isEqual: Bool
    public var gap: Double
    public var rowGap: Double
    /// Where a cell that doesn't stretch sits in its column. In its row it is centred.
    public var alignment: Alignment

    public init(columns: Int, isEqual: Bool = false, gap: Double = 8, rowGap: Double? = nil, alignment: Alignment = .start) {
        self.columns = max(1, columns)
        self.isEqual = isEqual
        self.gap = gap
        self.rowGap = rowGap ?? gap
        self.alignment = alignment
    }

    public func width(children: [Extent]) -> Extent { columnExtents(children).stacked(gap: gap) }

    public func placeX(in width: Double, children: [Extent]) -> [Segment] {
        let segments = columnExtents(children).divide(width, gap: gap)
        return children.enumerated().map { i, child in child.aligned(in: segments[i % columns], alignment) }
    }

    public func height(at width: Double, children: [Extent]) -> Extent { rowExtents(children).stacked(gap: rowGap) }

    public func placeY(in height: Double, children: [Extent]) -> [Segment] {
        let segments = rowExtents(children).divide(height, gap: rowGap)
        return children.enumerated().map { i, child in child.aligned(in: segments[i / columns], .center) }
    }

    private func columnExtents(_ children: [Extent]) -> [Extent] {
        if isEqual {
            let widest = children.overlaid
            let column = Extent(min: widest.min, preferred: widest.preferred, stretch: Stretch(rank: max(1, widest.stretch.rank)))
            return Array(repeating: column, count: columns)
        }
        return (0..<columns).map { column in
            stride(from: column, to: children.count, by: columns).map { children[$0] }.overlaid
        }
    }

    private func rowExtents(_ children: [Extent]) -> [Extent] {
        stride(from: 0, to: children.count, by: columns).map { children[$0..<min($0 + columns, children.count)].map { $0 }.overlaid }
    }
}

extension Extent {
    fileprivate func aligned(in cell: Segment, _ alignment: Alignment) -> Segment {
        let own = [self].align(in: cell.length, alignment)[0]
        return Segment(start: cell.start + own.start, length: own.length)
    }
}

extension UIElement {
    /// Rows and columns, filled in reading order. A column stretches if something in it does.
    /// `.empty` leaves a cell blank. A child hidden with `show` isn't there, so those after
    /// it move up.
    public static func grid(columns: Int, gap: Double = 8, rowGap: Double? = nil, alignment: Alignment = .start,
                            _ children: [UIElement]) -> UIElement {
        UIElement(GridArrangement(columns: columns, gap: gap, rowGap: rowGap, alignment: alignment), children)
    }

    /// A grid whose columns all have the same width, and fill the width there is.
    public static func grid(equalColumns: Int, gap: Double = 8, rowGap: Double? = nil, alignment: Alignment = .center,
                            _ children: [UIElement]) -> UIElement {
        UIElement(GridArrangement(columns: equalColumns, isEqual: true, gap: gap, rowGap: rowGap, alignment: alignment), children)
    }

    /// Nothing, taking no space.
    public static var empty: UIElement { UIElement(Border(.zero)) }
}
