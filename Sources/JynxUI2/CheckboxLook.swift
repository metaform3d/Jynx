import Jynx

/// A square box with a check mark when on.
public struct CheckboxLook: BooleanLook {
    public var accent = Color(hex: 0x3478F6)
    public var mark = Color.white
    public var box = Color.white
    public var border = Color(hex: 0x9CA3AF)

    public init() {}

    public func draw(isOn: Bool, isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas) {
        let dim = isEnabled ? 1 : 0.4
        let side = min(bounds.width, bounds.height)
        let x = bounds.x + (bounds.width - side) / 2, y = bounds.y + (bounds.height - side) / 2
        let fill = (isOn ? accent : box).mixed(with: .black, isPressed ? 0.15 : 0)
        canvas.fillRoundedRect(x: x, y: y, width: side, height: side, radius: side * 0.22, color: fill.opacity(dim))
        if isOn {
            var check = Path()
            check.move(to: x + side * 0.25, y + side * 0.53)
            check.line(to: x + side * 0.42, y + side * 0.70)
            check.line(to: x + side * 0.75, y + side * 0.31)
            canvas.stroke(check, color: mark.opacity(dim), lineWidth: side * 0.11)
        } else {
            let line = side * 0.07
            canvas.strokeRoundedRect(x: x + line / 2, y: y + line / 2, width: side - line, height: side - line,
                                     radius: side * 0.2, color: border.opacity(dim), lineWidth: line)
        }
    }
}
