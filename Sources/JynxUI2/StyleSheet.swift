import Jynx

/// A name for what an element is (`.dialog`), or for the state it is in (`.hovered`). What
/// that looks like is up to the `StyleSheet`. Declare them in an extension:
///
///     extension StyleTag {
///         static let dialog = StyleTag("dialog")
///     }
///
/// Those below are what JynxUI2 uses itself. Every `StyleSheet` has a look for them, to be
/// changed by adding to it.
public struct StyleTag: Hashable, Sendable {
    public let name: String

    /// Tags with the same name are the same tag.
    public init(_ name: String) { self.name = name }
}

extension StyleTag {
    /// Every button with a title has this, before its other tags.
    public static let button = StyleTag("button")
    /// A button for an action that matters less.
    public static let secondary = StyleTag("secondary")
}

/// States, which elements get by themselves while they are in them. What is inside an element
/// has its states too, so the title of a button knows when the button is pressed.
extension StyleTag {
    /// The pointer is over it, not pressing.
    public static let hovered = StyleTag("hovered")
    public static let pressed = StyleTag("pressed")
    /// See `UIElement.enable`. It comes after the others.
    public static let disabled = StyleTag("disabled")
}

/// What each tag changes in a `Style`.
///
///     extension StyleSheet {
///         static func app(_ theme: Theme) -> StyleSheet {
///             var sheet = StyleSheet(theme)
///             sheet.add(.dialog) { $0.fill = theme.surface; $0.cornerRadius = 12 }
///             sheet.add(.delete) { $0.fill = .red; $0.text.color = .white }
///             sheet.add(.hovered) { $0.outline = Outline(theme.border) }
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

    /// A sheet with the theme's text, and only the tags that JynxUI2 uses itself.
    public init(_ theme: Theme = .light) {
        self.theme = theme
        text = TextStyle(theme)
        add(.button) {
            $0.padding = EdgeInsets(horizontal: 14, vertical: 7)
            $0.fill = theme.accent
            $0.cornerRadius = theme.cornerRadius
            $0.text.color = theme.onAccent
        }
        add(.secondary) { $0.fill = theme.control; $0.text.color = theme.text }
        add(.hovered) { $0.fill = $0.fill?.mixed(with: .black, 0.08) }
        add(.pressed) { $0.fill = $0.fill?.mixed(with: .black, 0.18) }
        add(.disabled) {
            $0.fill = $0.fill?.opacity(0.4)
            $0.outline = $0.outline.map { Outline($0.color.opacity(0.4), width: $0.width) }
            $0.text.color = $0.text.color.opacity(0.4)
        }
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
    public func style(_ tags: [StyleTag], inside text: TextStyle? = nil) -> Style {
        var style = Style(text: text ?? self.text)
        style.gap = gap
        apply(tags, to: &style)
        return style
    }

    /// `style` as it looks in these states. They can't change anything's size, so what they do to
    /// `padding`, `gap`, `minSize` or the text's font and size is ignored: hovering over
    /// something never moves the rest.
    public func style(_ style: Style, in states: [StyleTag]) -> Style {
        guard !states.isEmpty else { return style }
        var result = style
        apply(states, to: &result)
        result.padding = style.padding
        result.gap = style.gap
        result.minSize = style.minSize
        result.text.font = style.text.font
        result.text.size = style.text.size
        return result
    }

    private func apply(_ tags: [StyleTag], to style: inout Style) {
        for tag in tags {
            for change in changes[tag] ?? [] { change(&style) }
        }
    }
}
