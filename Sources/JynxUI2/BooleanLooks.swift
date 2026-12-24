import Jynx

/// A square box with a check mark when on.
public struct CheckboxLook: BooleanLook {
    public var side: Double

    public init(side: Double = 20) { self.side = side }

    public var size: Size { Size(width: side, height: side) }

    public func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let x = bounds.x, y = bounds.y, theme = state.theme
        canvas.fillRoundedRect(x: x, y: y, width: side, height: side, radius: side * 0.22,
                               color: state.shaded(isOn ? theme.accent : theme.surface))
        if isOn {
            var check = Path()
            check.move(to: x + side * 0.25, y + side * 0.53)
            check.line(to: x + side * 0.42, y + side * 0.70)
            check.line(to: x + side * 0.75, y + side * 0.31)
            canvas.stroke(check, color: state.dimmed(theme.onAccent), lineWidth: side * 0.11)
        } else {
            let line = side * 0.07
            canvas.strokeRoundedRect(x: x + line / 2, y: y + line / 2, width: side - line, height: side - line,
                                     radius: side * 0.2, color: state.dimmed(theme.mutedText), lineWidth: line)
        }
    }
}

/// A sliding switch.
public struct SwitchLook: BooleanLook {
    public var size = Size(width: 36, height: 20)

    public init() {}

    public func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let radius = size.height / 2, theme = state.theme
        canvas.fillRoundedRect(x: bounds.x, y: bounds.y, width: size.width, height: size.height, radius: radius,
                               color: state.shaded(isOn ? theme.accent : theme.control.mixed(with: theme.text, 0.12)))
        canvas.fillCircle(x: isOn ? bounds.x + size.width - radius : bounds.x + radius, y: bounds.y + radius,
                          radius: radius - 2.5, color: state.dimmed(.white))
    }
}
