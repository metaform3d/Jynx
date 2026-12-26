import Jynx

// The tags that JynxUI2 uses itself, and what they look like in every sheet until more is
// added to them.

/// Kinds of control. An element has its kind before its other tags.
extension StyleTag {
    /// A button with a title.
    public static let button = StyleTag("button")
    /// On a button for an action that matters less.
    public static let secondary = StyleTag("secondary")
    /// The mark is in the text's colour.
    public static let checkbox = StyleTag("checkbox")
    /// The knob is in the text's colour.
    public static let `switch` = StyleTag("switch")
    /// One drawn by an app's own `BooleanLook`. It has no look until you add one.
    public static let toggle = StyleTag("toggle")
    /// Has a `SliderStyle` too.
    public static let slider = StyleTag("slider")
    public static let choice = StyleTag("choice")
    /// One of the titles in a choice.
    public static let option = StyleTag("option")
    /// Has a `TextFieldStyle` too.
    public static let textField = StyleTag("textField")
    /// A round button that closes a modal. The mark is in the text's colour.
    public static let dismiss = StyleTag("dismiss")
    /// On a dismiss button for `.ok`.
    public static let confirm = StyleTag("confirm")
    /// Has a `ListStyle` too.
    public static let list = StyleTag("list")
    /// As wide as its `minSize`.
    public static let scrollBar = StyleTag("scrollBar")
    /// A thin line between things.
    public static let divider = StyleTag("divider")
    /// Around the control that has the keyboard. Its outline is outside the control.
    public static let focusRing = StyleTag("focusRing")
}

/// States, which elements get by themselves while they are in them. What is inside an element
/// has its states too, so the title of a button knows when the button is pressed.
extension StyleTag {
    /// A checkbox or switch that is on.
    public static let on = StyleTag("on")
    /// The one in a choice.
    public static let selected = StyleTag("selected")
    /// A text field that has the keyboard.
    public static let focused = StyleTag("focused")
    /// The pointer is over it, not pressing.
    public static let hovered = StyleTag("hovered")
    public static let pressed = StyleTag("pressed")
    /// See `UIElement.enable`. It comes after the others.
    public static let disabled = StyleTag("disabled")
}

public struct SliderStyle: StyleValues {
    public var track: Color
    public var trackHeight = 4.0
    /// The part of the track before the knob.
    public var bar: Color
    public var knob: Color
    public var knobDiameter = 16.0
    public var knobOutline: Outline

    public init(_ theme: Theme) {
        track = theme.control.mixed(with: theme.text, 0.08)
        bar = theme.accent
        knob = theme.surface
        knobOutline = Outline(theme.accent, width: 1.5)
    }
}

public struct TextFieldStyle: StyleValues {
    public var placeholder: Color
    public var caret: Color
    /// Behind selected text.
    public var selection: Color

    public init(_ theme: Theme) {
        placeholder = theme.mutedText
        caret = theme.accent
        selection = theme.accent.opacity(0.3)
    }
}

public struct ListStyle: StyleValues {
    /// Width of the space for the grips, left of the rows.
    public var gripWidth = 26.0
    /// Width of the space for the delete marks, right of the rows.
    public var deleteWidth = 26.0
    public var mark: Color
    public var pressedMark: Color
    /// Shows where a dragged row goes.
    public var dropLine: Outline
    /// Over the row being dragged.
    public var draggedRow: Color
    public var draggedRadius: Double

    public init(_ theme: Theme) {
        mark = theme.mutedText
        pressedMark = theme.accent
        dropLine = Outline(theme.accent, width: 3)
        draggedRow = theme.accent.opacity(0.15)
        draggedRadius = theme.cornerRadius
    }
}

extension StyleSheet {
    mutating func addStandardTags() {
        let theme = theme
        add(.button) {
            $0.padding = EdgeInsets(horizontal: 14, vertical: 7)
            $0.fill = theme.accent
            $0.cornerRadius = theme.cornerRadius
            $0.text.color = theme.onAccent
        }
        add(.secondary) { $0.fill = theme.control; $0.text.color = theme.text }
        add(.checkbox) {
            $0.minSize = Size(width: 20, height: 20)
            $0.fill = theme.surface
            $0.outline = Outline(theme.mutedText, width: 1.4)
            $0.cornerRadius = 4.4
            $0.text.color = theme.onAccent
        }
        add(.switch) {
            $0.minSize = Size(width: 36, height: 20)
            $0.fill = theme.control.mixed(with: theme.text, 0.12)
            $0.cornerRadius = .infinity
            $0.text.color = .white
        }
        add(.toggle) { _ in }
        add(.slider) { $0.minSize.height = 20 }
        add(.choice) { $0.fill = theme.control; $0.cornerRadius = theme.cornerRadius; $0.gap = .zero; $0.text.color = theme.text }
        add(.option) { $0.padding = EdgeInsets(horizontal: 12, vertical: 6); $0.cornerRadius = theme.cornerRadius }
        add(.textField) {
            $0.padding = EdgeInsets(horizontal: 10, vertical: 7)
            $0.fill = theme.surface
            $0.outline = Outline(theme.border)
            $0.cornerRadius = theme.cornerRadius
            $0.text.color = theme.text
        }
        add(.dismiss) {
            $0.minSize = Size(width: 30, height: 30)
            $0.fill = theme.control
            $0.outline = Outline(theme.border)
            $0.cornerRadius = .infinity
            $0.text.color = theme.text
        }
        add(.confirm) { $0.fill = theme.accent; $0.outline = nil; $0.text.color = theme.onAccent }
        add(.list) { _ in }
        add(.divider) { $0.minSize.height = 1; $0.fill = theme.divider }
        add(.scrollBar) { $0.minSize.width = 4; $0.fill = theme.mutedText.opacity(0.45); $0.cornerRadius = .infinity }
        add(.focusRing) { $0.outline = Outline(theme.focusRing, width: 2); $0.cornerRadius = theme.cornerRadius + 2 }

        // A finger needs about 44 points.
        addForTouch(.button) { $0.minSize = Size(width: 44, height: 44) }
        addForTouch(.checkbox) { $0.minSize = Size(width: 30, height: 30) }
        addForTouch(.switch) { $0.minSize = Size(width: 52, height: 30) }
        addForTouch(.slider) { $0.minSize.height = 44; $0[SliderStyle.self].knobDiameter = 26 }
        addForTouch(.option) { $0.minSize = Size(width: 44, height: 44) }
        addForTouch(.textField) { $0.minSize.height = 44 }
        addForTouch(.dismiss) { $0.minSize = Size(width: 44, height: 44) }
        addForTouch(.list) { $0[ListStyle.self].gripWidth = 40; $0[ListStyle.self].deleteWidth = 40 }

        add(.on) { $0.fill = theme.accent; $0.outline = nil }
        add(.selected) { $0.fill = theme.accent; $0.text.color = theme.onAccent }
        add(.focused) { $0.outline = Outline(theme.accent, width: 2) }
        add(.hovered) { $0.shade = 0.08 }
        add(.pressed) { $0.shade = 0.18 }
        add(.disabled) { $0.opacity = 0.4 }
    }
}
