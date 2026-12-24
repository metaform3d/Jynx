import Jynx

/// What a look needs to know to draw a control, besides its value.
public struct ControlState {
    public var isPressed: Bool
    /// The pointer is over it. (Not when disabled.)
    public var isHovered: Bool
    public var isEnabled: Bool
    /// As changed by the states it is in.
    public var style: Style

    public init(isPressed: Bool = false, isHovered: Bool = false, isEnabled: Bool = true, style: Style) {
        self.isPressed = isPressed
        self.isHovered = isHovered
        self.isEnabled = isEnabled
        self.style = style
    }

    public var theme: Theme { style.theme }
    public func dimmed(_ color: Color) -> Color { style.dimmed(color) }
    public func shaded(_ color: Color) -> Color { style.shaded(color) }
}

extension ClickTracker {
    /// For a layer's `states`.
    public var states: [StyleTag] { isPressed ? [.pressed] : isHovered ? [.hovered] : [] }
}
