import Jynx

/// The values that say how an element looks. A `StyleSheet` works them out from its tags.
///
/// Only `text` passes down to the elements inside. The rest is about the element itself.
public struct Style: Equatable, Sendable {
    /// Space inside the element's edges, around what it contains.
    public var padding = EdgeInsets.zero
    /// Space between its children: `width` between those side by side, `height` between those
    /// above each other. A row uses only the width, a column only the height, and a grid both.
    public var gap = Size(width: 8, height: 8)
    /// It is at least this large, padding included. If its content needs less, that is centred.
    public var minSize = Size.zero

    /// What is drawn behind it. Nothing if nil.
    public var fill: Color?
    public var outline: Outline?
    /// Of the fill and the outline.
    public var cornerRadius = 0.0

    /// For the text in it, and in everything inside it.
    public var text: TextStyle

    public init(text: TextStyle = TextStyle()) { self.text = text }
}

/// A line just inside an element's edges.
public struct Outline: Equatable, Sendable {
    public var color: Color
    public var width: Double

    public init(_ color: Color, width: Double = 1) {
        self.color = color
        self.width = width
    }
}

public struct TextStyle: Equatable, Sendable {
    public var font: Font
    public var size: Double
    public var color: Color

    /// Ordinary text in a theme.
    public init(_ theme: Theme) { self.init(font: theme.font, size: theme.fontSize, color: theme.text) }

    public init(font: Font = .default, size: Double = 14, color: Color = Theme.light.text) {
        self.font = font
        self.size = size
        self.color = color
    }

    public static func == (a: TextStyle, b: TextStyle) -> Bool {
        a.font === b.font && a.size == b.size && a.color == b.color
    }
}

/// How the padding and minimum size of a style act on what is inside.
extension Style {
    /// What the element needs in one dimension, given what its content does.
    static func outer(_ content: Extent, padding: Double, minimum: Double) -> Extent {
        let own = content.grown(by: padding)
        return Extent(min: max(own.min, minimum), preferred: max(own.preferred, minimum), stretch: own.stretch)
    }

    /// Where the content goes in `length`. Space that is only there because of `minimum` is
    /// divided over both sides, unless the content stretches.
    static func inner(_ content: Extent, in length: Double, before: Double, after: Double, minimum: Double) -> Segment {
        let extra = content.stretch.isFixed ? max(0, minimum - before - after - content.preferred) : 0
        return Segment(start: before + extra / 2, length: length - before - after - extra)
    }
}
