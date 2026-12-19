import Jynx2D
import JynxCore

/// How a grid column (or row) gets its size.
public struct GridTrack: Sendable {
    public enum Sizing: Sendable, Equatable {
        /// As big as its largest cell.
        case auto
        /// Exactly this many points.
        case fixed(Double)
        /// A share (by weight) of the space the other tracks leave. With no limit on the
        /// grid's size, as big as its largest cell instead.
        case flex(Double)
    }

    public var sizing: Sizing
    /// Where cells sit across the track (horizontally in a column, vertically in a row).
    /// Nil uses the grid's `alignment` (columns) or `rowAlignment` (rows).
    public var alignment: Alignment?

    public init(_ sizing: Sizing, alignment: Alignment? = nil) {
        self.sizing = sizing; self.alignment = alignment
    }

    public static var auto: GridTrack { GridTrack(.auto) }
    public static func auto(alignment: Alignment) -> GridTrack { GridTrack(.auto, alignment: alignment) }
    public static func fixed(_ length: Double, alignment: Alignment? = nil) -> GridTrack {
        GridTrack(.fixed(length), alignment: alignment)
    }
    public static func flex(_ weight: Double = 1, alignment: Alignment? = nil) -> GridTrack {
        GridTrack(.flex(weight), alignment: alignment)
    }
}

/// A table-like layout with aligned columns, for forms, settings, legends and keypads. Children
/// fill the cells left to right, a row at a time. A row is as tall as its tallest cell unless
/// `rows` says otherwise.
///
/// ```swift
/// Grid(columns: [.auto(alignment: .end), .flex()]) {
///     Label("Name");   TextField(text: name)
///     Label("Volume"); Slider(value: volume)
///     Button("Save") { save() }.gridSpan(2)
/// }
/// ```
///
/// - `.gridSpan(n)` makes a cell take `n` columns. One that doesn't fit in what's left of a
///   row starts the next. Spanning cells don't size `.auto` columns.
/// - Use `Node()` for an empty cell. Hidden children take no cell, so the cells after them
///   move up.
/// - The children are fixed when the grid is made: for content that changes, put a `Dynamic`
///   or `ForEach` in a cell, or rebuild with `setChildren`.
@MainActor
open class Grid: Node {
    public var columns: [GridTrack] { didSet { setNeedsLayout() } }
    /// Row sizes from the top. Rows past the end of the list are `.auto`.
    public var rows: [GridTrack] { didSet { setNeedsLayout() } }
    public var columnSpacing: Double { didSet { setNeedsLayout() } }
    public var rowSpacing: Double { didSet { setNeedsLayout() } }
    /// Horizontal placement in a cell, for columns without their own. `.stretch` fills the cell
    /// (except for children with a fixed or maximum width).
    public var alignment: Alignment { didSet { setNeedsLayout() } }
    /// Vertical placement in a cell, for rows without their own.
    public var rowAlignment: Alignment { didSet { setNeedsLayout() } }

    public init(columns: [GridTrack], rows: [GridTrack] = [], columnSpacing: Double = 12, rowSpacing: Double = 8,
                alignment: Alignment = .stretch, rowAlignment: Alignment = .center,
                @NodeBuilder _ content: () -> [Node]) {
        if columns.isEmpty { clientAPIUsageError("Grid(columns: []): a grid needs at least one column; using one .auto column") }
        self.columns = columns.isEmpty ? [.auto] : columns
        self.rows = rows
        self.columnSpacing = columnSpacing; self.rowSpacing = rowSpacing
        self.alignment = alignment; self.rowAlignment = rowAlignment
        super.init()
        setChildren(content())
    }

    /// `count` equal columns, each a `.flex(1)` share: a keypad or a grid of tiles.
    public convenience init(equalColumns count: Int, spacing: Double = 8, @NodeBuilder _ content: () -> [Node]) {
        self.init(columns: Array(repeating: .flex(), count: max(1, count)), columnSpacing: spacing, rowSpacing: spacing,
                  content)
    }

    struct Cell {
        let node: Node
        let row: Int, column: Int, span: Int
    }

    /// Visible children in reading order, with their places.
    func cells() -> (cells: [Cell], rowCount: Int) {
        let count = columns.count
        var cells: [Cell] = []
        var row = 0, column = 0
        for child in children where !child.isHidden {
            let span = min(max(1, child.gridColumnSpan), count)
            if column + span > count { row += 1; column = 0 }
            cells.append(Cell(node: child, row: row, column: column, span: span))
            column += span
            if column == count { row += 1; column = 0 }
        }
        return (cells, column == 0 ? row : row + 1)
    }

    private func rowTrack(_ index: Int) -> GridTrack { index < rows.count ? rows[index] : .auto }

    /// Track lengths: fixed ones as given, auto ones at `natural`, flex ones sharing what's left
    /// of `available` (or at `natural` when `available` is infinite).
    static func lengths(_ tracks: [GridTrack], natural: [Double], available: Double, spacing: Double) -> [Double] {
        var lengths = [Double](repeating: 0, count: tracks.count)
        var flexTotal = 0.0
        for (i, track) in tracks.enumerated() {
            switch track.sizing {
            case .auto: lengths[i] = natural[i]
            case .fixed(let length): lengths[i] = max(0, length)
            case .flex(let weight): flexTotal += max(0, weight)
            }
        }
        guard flexTotal > 0 else { return lengths }
        let left = max(0, available - lengths.reduce(0, +) - spacing * Double(max(0, tracks.count - 1)))
        for (i, track) in tracks.enumerated() {
            guard case .flex(let weight) = track.sizing else { continue }
            lengths[i] = available.isFinite ? left * max(0, weight) / flexTotal : natural[i]
        }
        return lengths
    }

    private func span(_ lengths: [Double], from start: Int, count: Int, spacing: Double) -> Double {
        lengths[start..<start + count].reduce(0, +) + spacing * Double(count - 1)
    }

    /// Column widths, then row heights, for a grid with at most `available` inside its padding.
    private func solve(_ available: Size) -> (cells: [Cell], widths: [Double], heights: [Double]) {
        let (cells, rowCount) = cells()
        // Columns: auto ones by their largest single-column cell (flexible ones too, for an
        // unlimited width).
        var naturalWidths = [Double](repeating: 0, count: columns.count)
        for cell in cells where cell.span == 1 {
            let sizing = columns[cell.column].sizing
            if case .fixed = sizing { continue }
            if case .flex = sizing, available.width.isFinite { continue }
            let width = cell.node.measure(Size(width: available.width, height: .infinity)).width
            naturalWidths[cell.column] = max(naturalWidths[cell.column], width)
        }
        let widths = Self.lengths(columns, natural: naturalWidths, available: available.width, spacing: columnSpacing)

        // Rows: each cell measured at its column width (text wraps to it).
        var naturalHeights = [Double](repeating: 0, count: rowCount)
        for cell in cells {
            let width = span(widths, from: cell.column, count: cell.span, spacing: columnSpacing)
            let height = cell.node.measure(Size(width: width, height: .infinity)).height
            naturalHeights[cell.row] = max(naturalHeights[cell.row], height)
        }
        let rowTracks = (0..<rowCount).map(rowTrack)
        let heights = Self.lengths(rowTracks, natural: naturalHeights, available: available.height, spacing: rowSpacing)
        return (cells, widths, heights)
    }

    override open func measureContent(_ available: Size) -> Size {
        let (cells, widths, heights) = solve(available)
        guard !cells.isEmpty else { return .zero }
        var width = widths.reduce(0, +) + columnSpacing * Double(widths.count - 1)
        var height = heights.reduce(0, +) + rowSpacing * Double(max(0, heights.count - 1))
        // Flexible tracks take all the space there is, like flexible children in a stack.
        if available.width.isFinite, columns.contains(where: { if case .flex = $0.sizing { true } else { false } }) {
            width = max(width, available.width)
        }
        if available.height.isFinite, (0..<heights.count).contains(where: { if case .flex = rowTrack($0).sizing { true } else { false } }) {
            height = max(height, available.height)
        }
        return Size(width: width, height: height)
    }

    override open func layoutChildren(in bounds: Rect) {
        let (cells, widths, heights) = solve(Size(width: bounds.width, height: bounds.height))
        var xs = [Double](), ys = [Double]()
        var x = bounds.x, y = bounds.y
        for width in widths { xs.append(x); x += width + columnSpacing }
        for height in heights { ys.append(y); y += height + rowSpacing }

        for cell in cells {
            let node = cell.node
            let cellWidth = span(widths, from: cell.column, count: cell.span, spacing: columnSpacing)
            let cellHeight = heights[cell.row]
            let size = node.measure(Size(width: cellWidth, height: cellHeight))
            let (dx, w) = Self.fit(size.width, in: cellWidth,
                                   alignment: columns[cell.column].alignment ?? alignment,
                                   stretches: node.width == nil && node.maxWidth >= cellWidth)
            let (dy, h) = Self.fit(size.height, in: cellHeight,
                                   alignment: rowTrack(cell.row).alignment ?? rowAlignment,
                                   stretches: node.height == nil && node.maxHeight >= cellHeight)
            node.place(Rect(x: xs[cell.column] + dx, y: ys[cell.row] + dy, width: w, height: h))
        }
    }

    /// Offset and length of something `measured` long in a cell `length` long.
    static func fit(_ measured: Double, in length: Double, alignment: Alignment, stretches: Bool) -> (Double, Double) {
        if alignment == .stretch && stretches { return (0, length) }
        let size = min(measured, length)
        switch alignment {
        case .start, .stretch: return (0, size)
        case .center: return ((length - size) / 2, size)
        case .end: return (length - size, size)
        }
    }
}

extension Node {
    /// In a `Grid`: take `columns` columns.
    @discardableResult public func gridSpan(_ columns: Int) -> Self {
        gridColumnSpan = max(1, columns); setNeedsLayout(); return self
    }
}
