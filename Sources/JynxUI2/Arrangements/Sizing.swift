import Jynx

// Modifiers for how much space an element asks for, and where it sits in the space it gets.

/// Asks for something else than its child does. The child fills whatever space that gives.
struct Adjusted: Arrangement {
    enum Change: Equatable {
        case none
        /// This length, or less if there isn't room, but enough for the child.
        case prefer(Double)
        /// Never less than the child prefers.
        case keepPreferred
        /// From the child's smallest, with this much stretch.
        case stretch(Stretch)

        func callAsFunction(_ content: Extent) -> Extent {
            switch self {
            case .none: content
            case .prefer(let length): Extent(min: min(content.min, length), preferred: max(content.min, length))
            case .keepPreferred: Extent(min: content.preferred, stretch: content.stretch)
            case .stretch(let stretch): Extent(min: content.min, stretch: stretch)
            }
        }
    }

    var width = Change.none
    var height = Change.none

    func width(children: [Extent]) -> Extent { width(children.overlaid) }
    func height(at width: Double, children: [Extent]) -> Extent { height(children.overlaid) }
}

/// Takes all the space there is, in the directions that have an alignment, and puts its child
/// somewhere in it.
struct Aligned: Arrangement {
    var horizontal: Alignment?
    var vertical: Alignment?

    func width(children: [Extent]) -> Extent { filling(children.overlaid, if: horizontal != nil) }
    func placeX(in width: Double, children: [Extent]) -> [Segment] { children.align(in: width, horizontal ?? .stretch) }
    func height(at width: Double, children: [Extent]) -> Extent { filling(children.overlaid, if: vertical != nil) }
    func placeY(in height: Double, children: [Extent]) -> [Segment] { children.align(in: height, vertical ?? .stretch) }

    private func filling(_ extent: Extent, if fills: Bool) -> Extent {
        guard fills, extent.stretch.isFixed else { return extent }
        return Extent(min: extent.min, preferred: extent.preferred, stretch: Stretch())
    }
}

extension UIElement {
    /// A size of its own, which the content fills. It gets smaller if there is less space, but
    /// is never too small for the content.
    public func frame(width: Double? = nil, height: Double? = nil) -> UIElement {
        UIElement(Adjusted(width: width.map { .prefer($0) } ?? .none, height: height.map { .prefer($0) } ?? .none), [self])
    }

    /// Never narrower than it would like to be, so text in it stays on one line.
    public func keepWidth() -> UIElement {
        UIElement(Adjusted(width: .keepPreferred), [self])
    }

    /// Takes `count` shares of a row's slack, starting from its smallest width.
    public func hStretch(_ count: Int = 1, rank: Int = 1) -> UIElement {
        UIElement(Adjusted(width: .stretch(Stretch(rank: rank, count: count))), [self])
    }

    /// Takes all the width there is, and sits somewhere in it.
    public func hAlign(_ alignment: Alignment) -> UIElement { UIElement(Aligned(horizontal: alignment), [self]) }

    /// Takes all the height there is, and sits somewhere in it.
    public func vAlign(_ alignment: Alignment) -> UIElement { UIElement(Aligned(vertical: alignment), [self]) }

    /// In the middle of all the space there is.
    public func centered() -> UIElement { UIElement(Aligned(horizontal: .center, vertical: .center), [self]) }

    /// The first of several versions that has the width it prefers, or else the last. List
    /// them from wide to narrow:
    ///
    ///     .firstFitting([ .hStack([title, buttons]), .vStack([title, buttons]) ])
    ///
    /// Only the width matters, as widths are settled before heights. The other versions are
    /// hidden; each keeps its own state, such as a press or how far it is scrolled.
    public static func firstFitting(_ versions: [UIElement]) -> UIElement {
        var element = UIElement(Border(.zero), versions)
        element.showsFirstFitting = true
        return element
    }
}
