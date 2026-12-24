import Jynx

/// Where an element's children go, and how much space the element needs. It draws nothing.
///
/// The four methods are the four steps of a layout, in the order they run. Widths are settled
/// for the whole tree before any height is asked for, so a height can depend on the width.
///
/// Results are kept: a step runs again only when what it is given is different, or when the
/// arrangement isn't equal to the one of the last layout. So the answers may only depend on
/// those, and an arrangement is best a struct of plain values, which Swift can compare by itself.
@MainActor
public protocol Arrangement: Equatable, Sendable {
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
    func equals(_ other: any Arrangement) -> Bool { other as? Self == self }

    public func placeX(in width: Double, children: [Extent]) -> [Segment] { children.align(in: width, .stretch) }
    public func placeY(in height: Double, children: [Extent]) -> [Segment] { children.align(in: height, .stretch) }
}
