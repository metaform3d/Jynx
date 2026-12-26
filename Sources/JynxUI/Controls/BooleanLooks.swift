import Jynx

/// A box with a check mark when on.
public struct CheckboxLook: BooleanLook {
    public init() {}

    public var kind: StyleTag { .checkbox }

    public func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        canvas.drawBox(state.style, in: bounds)
        guard isOn else { return }
        let side = min(bounds.width, bounds.height)
        let x = bounds.x + (bounds.width - side) / 2, y = bounds.y + (bounds.height - side) / 2
        var check = Path()
        check.move(to: x + side * 0.25, y + side * 0.53)
        check.line(to: x + side * 0.42, y + side * 0.70)
        check.line(to: x + side * 0.75, y + side * 0.31)
        canvas.stroke(check, color: state.dimmed(state.style.text.color), lineWidth: side * 0.11)
    }
}

/// A sliding switch.
public struct SwitchLook: BooleanLook {
    public init() {}

    public var kind: StyleTag { .switch }

    public func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        canvas.drawBox(state.style, in: bounds)
        let radius = bounds.height / 2
        canvas.fillCircle(x: isOn ? bounds.maxX - radius : bounds.x + radius, y: bounds.y + radius,
                          radius: radius * 0.75, color: state.dimmed(state.style.text.color))
    }
}

extension BooleanLook where Self == CheckboxLook {
    public static var checkbox: CheckboxLook { CheckboxLook() }
}

extension BooleanLook where Self == SwitchLook {
    public static var `switch`: SwitchLook { SwitchLook() }
}
