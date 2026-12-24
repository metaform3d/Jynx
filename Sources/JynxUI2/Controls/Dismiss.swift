import Jynx
import Observation

/// A round button face: a check mark for `.ok`, an X for any other result.
public struct DismissFace<Model: AnyObject & Observable>: ButtonFace {
    public var result: ModalResult
    public var diameter: Double

    public init(_ result: ModalResult, diameter: Double = 30) {
        self.result = result
        self.diameter = diameter
    }

    public var width: Extent { Extent(min: diameter) }
    public var height: Extent { Extent(min: diameter) }

    public func draw(_ model: Model, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let theme = state.theme, isOK = result == .ok
        let x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2, r = diameter / 2
        canvas.fillCircle(x: x, y: y, radius: r, color: state.shaded(isOK ? theme.accent : theme.control))
        var mark = Path()
        if isOK {
            let s = r * 0.42
            mark.move(to: x - s, y + s * 0.05)
            mark.line(to: x - s * 0.3, y + s * 0.72)
            mark.line(to: x + s, y - s * 0.62)
        } else {
            canvas.strokeCircle(x: x, y: y, radius: r - 0.5, color: state.dimmed(theme.border), lineWidth: 1)
            let s = r * 0.34
            mark.move(to: x - s, y - s); mark.line(to: x + s, y + s)
            mark.move(to: x + s, y - s); mark.line(to: x - s, y + s)
        }
        canvas.stroke(mark, color: state.dimmed(isOK ? theme.onAccent : theme.text), lineWidth: max(1.5, r * 0.14), cap: .square)
    }
}

extension UIElement {
    /// A round button that closes the modal it is in: a check mark for `.ok`, an X otherwise.
    /// What happens then is up to whoever showed the modal. Hold it back until a form is
    /// valid with `.enable(\.isValid)`.
    public static func dismiss(_ result: ModalResult) -> UIElement {
        let face = DismissFace<Model>(result)
        return UIElement(Box(width: face.width, height: face.height)) { context in
            ButtonLayer(context, face: face) { _ in context.app.dismissModalLayer(result) }
        }
    }

    /// The same as an ordinary button with a title.
    public static func dismiss(_ title: String, _ result: ModalResult, look: any ButtonLook = .filled) -> UIElement {
        UIElement(Border(look.padding), [.text(title, color: look.titleColor)]) { context in
            ButtonLayer(context, look: look) { _ in context.app.dismissModalLayer(result) }
        }
    }
}
