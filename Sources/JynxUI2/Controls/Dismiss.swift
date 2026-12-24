import Jynx
import Observation

extension UIElement {
    /// A round button that closes the modal it is in: a check mark for `.ok`, an X otherwise.
    /// What happens then is up to whoever showed the modal. Hold it back until a form is
    /// valid with `.enable(\.isValid)`.
    public static func dismiss(_ result: ModalResult) -> UIElement {
        let isOK = result == .ok
        let button = UIElement(.dismiss) { context in
            ButtonLayer(context, draw: { drawDismiss(isOK: isOK, $1, in: $2, on: $3) }) { _ in context.app.dismissModalLayer(result) }
        }
        return isOK ? button.tag(.confirm) : button
    }

    /// The same as an ordinary button with a title.
    public static func dismiss(_ title: String, _ result: ModalResult, _ tags: StyleTag...) -> UIElement {
        button(.text(title), tags) { context in ButtonLayer(context) { _ in context.app.dismissModalLayer(result) } }
    }
}

@MainActor
private func drawDismiss(isOK: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
    canvas.drawBox(state.style, in: bounds)
    let x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2, r = min(bounds.width, bounds.height) / 2
    var mark = Path()
    if isOK {
        let s = r * 0.42
        mark.move(to: x - s, y + s * 0.05)
        mark.line(to: x - s * 0.3, y + s * 0.72)
        mark.line(to: x + s, y - s * 0.62)
    } else {
        let s = r * 0.34
        mark.move(to: x - s, y - s); mark.line(to: x + s, y + s)
        mark.move(to: x + s, y - s); mark.line(to: x - s, y + s)
    }
    canvas.stroke(mark, color: state.dimmed(state.style.text.color), lineWidth: max(1.5, r * 0.14), cap: .square)
}
