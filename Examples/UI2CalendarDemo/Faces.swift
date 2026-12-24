import Jynx
import JynxUI2

/// A day of the year as a round button, in the colour of its mark.
struct DayFace: ButtonFace {
    let day: Int
    /// The day of the month.
    let number: Int

    var width: Extent { Extent(min: 28) }
    var height: Extent { Extent(min: 28) }

    func draw(_ year: Year, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2
        canvas.fillCircle(x: x, y: y, radius: 14, color: state.shaded(state.style[GoalColors.self][year[mark: day]]))
        canvas.fillText("\(number)", x: x, y: y, size: 14, color: state.dimmed(state.theme.onAccent),
                        font: state.theme.font, align: .center, baseline: .middle)
    }
}

/// A whole month as one button: a band for each day, as wide as there is room for.
struct MonthFace: ButtonFace {
    let days: Range<Int>

    var width: Extent { Extent(min: 130, stretch: Stretch()) }
    var height: Extent { Extent(min: 28) }

    func draw(_ year: Year, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let pitch = (bounds.width - 6) / 31  // so that days line up from month to month
        let shape = Rect(x: bounds.x, y: bounds.y, width: pitch * Double(days.count) + 6, height: bounds.height)
        canvas.fillRoundedRect(x: shape.x, y: shape.y, width: shape.width, height: shape.height, radius: 6,
                               color: state.theme.control.mixed(with: .black, 0.35))
        let colors = state.style[GoalColors.self]
        for (i, day) in days.enumerated() {
            canvas.fillRect(x: shape.x + 3 + pitch * Double(i), y: shape.y + 3, width: pitch * 0.8, height: shape.height - 6,
                            color: colors[year[mark: day]].opacity(year[isOver: day] ? 1 : 0.45))
        }
        if state.isPressed || state.isHovered {
            let line = state.isPressed ? 2.5 : 1
            canvas.strokeRoundedRect(x: shape.x + line / 2, y: shape.y + line / 2, width: shape.width - line, height: shape.height - line,
                                     radius: 6, color: state.theme.text, lineWidth: line)
        }
    }
}
