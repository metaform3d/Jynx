import Jynx

/// What a look needs to know to draw a control, besides its value.
public struct ControlState {
    public var isPressed: Bool
    public var isEnabled: Bool
    public var theme: Theme

    public init(isPressed: Bool = false, isEnabled: Bool = true, theme: Theme) {
        self.isPressed = isPressed
        self.isEnabled = isEnabled
        self.theme = theme
    }

    /// `color`, faded if the control is disabled.
    public func dimmed(_ color: Color) -> Color { color.opacity(isEnabled ? 1 : 0.4) }

    /// `color`, faded if the control is disabled and darker while it is pressed.
    public func shaded(_ color: Color) -> Color { dimmed(color.mixed(with: .black, isPressed ? 0.18 : 0)) }
}
