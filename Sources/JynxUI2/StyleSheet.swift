import Jynx

/// A name for what an element is (`.dialog`), or for the state it is in (`.hovered`). What
/// that looks like is up to the `StyleSheet`. Declare them in an extension:
///
///     extension StyleTag {
///         static let dialog = StyleTag("dialog")
///     }
///
/// JynxUI2 has tags of its own for controls and their states. Every `StyleSheet` has a look for
/// them, to be changed by adding to it.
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
    /// Whether changes from `addForTouch` apply. Nil: when the device is mainly used with a finger, as
    /// a phone or tablet is.
    public var isForTouch: Bool?
    private var changes: [StyleTag: [(change: Change, onlyForTouch: Bool)]] = [:]

    /// A sheet with the theme's text, and only the tags that JynxUI2 uses itself.
    public init(_ theme: Theme = .light) {
        self.theme = theme
        text = TextStyle(theme)
        addStandardTags()
    }

    /// Adds to what `tag` changes. It comes after what the tag changed already, so a variation
    /// of a sheet only has to say what is different.
    public mutating func add(_ tag: StyleTag, _ change: @escaping Change) {
        changes[tag, default: []].append((change, false))
    }

    /// Adds a change that is only for fingers, which need larger things, farther apart:
    ///
    ///     sheet.add(.day) { $0.minSize = Size(width: 28, height: 28) }
    ///     sheet.addForTouch(.day) { $0.minSize = Size(width: 40, height: 40) }
    ///
    /// It takes its place among the tag's other changes, so add it after those it should win from.
    /// JynxUI2's own controls have theirs from the start. See `isForTouch`.
    public mutating func addForTouch(_ tag: StyleTag, _ change: @escaping Change) {
        changes[tag, default: []].append((change, true))
    }

    /// Whether anything was added for `tag`.
    func knows(_ tag: StyleTag) -> Bool { changes[tag] != nil }

    /// The style of an element with these tags, inside one with the text style `text` (nil: an
    /// outermost element). A tag that the sheet doesn't have changes nothing; a layout prints a
    /// warning about it once, in debug builds. If that is as it should be, add an empty change.
    ///
    public func style(_ tags: [StyleTag], inside text: TextStyle? = nil) -> Style {
        var style = Style(text: text ?? self.text)
        style.gap = gap
        style.theme = theme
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
            for (change, onlyForTouch) in changes[tag] ?? [] where !onlyForTouch || isForTouch == true { change(&style) }
        }
    }
}

/// Tags in layouts that their sheets don't have: probably a tag whose look was forgotten.
@MainActor
enum UnknownTags {
    private(set) static var reported: Set<StyleTag> = []

    static func check(_ tags: [StyleTag], in sheet: StyleSheet) {
        #if DEBUG
        for tag in tags where !sheet.knows(tag) && reported.insert(tag).inserted {
            print("Jynx: a layout uses the tag \"\(tag.name)\", which its style sheet doesn't have")
        }
        #endif
    }
}
