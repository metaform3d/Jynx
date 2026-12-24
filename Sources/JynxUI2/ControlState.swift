import Jynx

/// What a look needs to know to draw a control, besides its value.
public struct ControlState {
    public var isPressed: Bool
    /// The pointer is over it. (Not when disabled.)
    public var isHovered: Bool
    public var isEnabled: Bool
    public var theme: Theme

    public init(isPressed: Bool = false, isHovered: Bool = false, isEnabled: Bool = true, theme: Theme) {
        self.isPressed = isPressed
        self.isHovered = isHovered
        self.isEnabled = isEnabled
        self.theme = theme
    }

    /// `color`, faded if the control is disabled.
    public func dimmed(_ color: Color) -> Color { color.opacity(isEnabled ? 1 : 0.4) }

    /// `color`, faded if the control is disabled, a little darker with the pointer over it,
    /// and more so while it is pressed.
    public func shaded(_ color: Color) -> Color { dimmed(color.mixed(with: .black, isPressed ? 0.18 : isHovered ? 0.08 : 0)) }
}
