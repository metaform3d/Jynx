import Jynx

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

extension UIElement {
    /// Empty space that takes up a row's slack.
    public static func hSpacer(rank: Int = 1) -> UIElement {
        UIElement(Box(width: Extent(min: 0, stretch: Stretch(rank: rank)), height: Extent(min: 0)))
    }

    /// Empty space that takes up a column's slack.
    public static func vSpacer(rank: Int = 1) -> UIElement {
        UIElement(Box(width: Extent(min: 0), height: Extent(min: 0, stretch: Stretch(rank: rank))))
    }

    /// Nothing, taking no space.
    public static var empty: UIElement { UIElement(Border(.zero)) }
}
