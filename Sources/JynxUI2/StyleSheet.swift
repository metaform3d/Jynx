import Jynx

/// A name for what an element is (`.dialog`), or for the state it is in (`.hovered`). What
/// that looks like is up to the `StyleSheet`. Declare them in an extension:
///
///     extension StyleTag {
///         static let dialog = StyleTag("dialog")
///     }
public struct StyleTag: Hashable, Sendable {
    public let name: String

    /// Tags with the same name are the same tag.
    public init(_ name: String) { self.name = name }
}

/// What each tag changes in a `Style`.
///
///     extension StyleSheet {
///         static func app(_ theme: Theme) -> StyleSheet {
///             var sheet = StyleSheet(theme)
///             sheet.add(.button) { $0.fill = theme.accent; $0.text.color = theme.onAccent }
///             sheet.add(.secondary) { $0.fill = theme.control; $0.text.color = theme.text }
///             sheet.add(.hovered) { $0.fill = $0.fill?.mixed(with: .black, 0.08) }
///             return sheet
///         }
///     }
///
/// Tags are applied in order, and each sees what those before it did. So the last one to set
/// a value wins, and one can adjust a value without knowing which tag it came from.
public struct StyleSheet: Sendable {
    public typealias Change = @Sendable (inout Style) -> Void

    /// The colours for controls that draw with a theme.
    public var theme: Theme
    /// For the outermost elements, which have nothing to get theirs from.
    public var text: TextStyle
    /// Between the children of any stack or grid, unless a tag on it says otherwise.
    public var gap = Size(width: 8, height: 8)
    private var changes: [StyleTag: [Change]] = [:]

    /// A sheet without tags, which uses the theme's text.
    public init(_ theme: Theme = .light) {
        self.theme = theme
        text = TextStyle(theme)
    }

    /// Adds to what `tag` changes. It comes after what the tag changed already, so a variation
    /// of a sheet only has to say what is different:
    ///
    ///     extension StyleSheet {
    ///         /// Larger buttons, farther apart, for fingers.
    ///         func forTouch() -> StyleSheet {
    ///             var sheet = self
    ///             sheet.add(.button) { $0.minSize.height = 44 }
    ///             sheet.add(.buttonRow) { $0.gap.width = 16 }
    ///             return sheet
    ///         }
    ///     }
    public mutating func add(_ tag: StyleTag, _ change: @escaping Change) {
        changes[tag, default: []].append(change)
    }

    /// The style of an element with these tags, inside one with the text style `text` (nil: an
    /// outermost element). A tag that the sheet doesn't have changes nothing.
    ///
    /// `states` are applied after `tags`. They can't change anything's size, so what they do to
    /// `padding`, `gap`, `minSize` or the text's font and size is ignored: hovering over
    /// something never moves the rest.
    public func style(_ tags: [StyleTag], states: [StyleTag] = [], inside text: TextStyle? = nil) -> Style {
        var style = Style(text: text ?? self.text)
        style.gap = gap
        apply(tags, to: &style)
        guard !states.isEmpty else { return style }

        let sized = style
        apply(states, to: &style)
        style.padding = sized.padding
        style.gap = sized.gap
        style.minSize = sized.minSize
        style.text.font = sized.text.font
        style.text.size = sized.text.size
        return style
    }

    private func apply(_ tags: [StyleTag], to style: inout Style) {
        for tag in tags {
            for change in changes[tag] ?? [] { change(&style) }
        }
    }
}
