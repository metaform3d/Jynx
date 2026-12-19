import Jynx2D
import JynxCore

/// How a modal layer was closed: passed to the completion given to `showModalLayer`.
public enum ModalResult: Hashable, Sendable {
    case ok
    case cancel
    /// Anything else, for modals with more than two ways out ("save", "discard"...).
    case custom(String)
}

extension Node {
    /// Closes the modal layer this node's UI is shown in. Returns false if it isn't in one.
    @discardableResult public func dismissModal(_ result: ModalResult) -> Bool {
        root?.dismissModal?(result) ?? false
    }
}

/// A round button that closes the modal layer it's in: an X for `.cancel` (and custom
/// results), a check mark for `.ok`. Use `.disabled(when:)` to hold OK back until a form is
/// valid. In a UI that isn't shown as a modal it does nothing.
@MainActor
public final class DismissButton: Node {
    public let result: ModalResult
    /// Diameter in points.
    public var diameter: Double { didSet { setNeedsLayout() } }

    public init(_ result: ModalResult = .cancel, diameter: Double = 30) {
        self.result = result
        self.diameter = diameter
        super.init()
    }

    override public var isInteractive: Bool { true }
    override public var acceptsFocus: Bool { true }

    override public func measureContent(_ available: Size) -> Size {
        Size(width: diameter, height: diameter)
    }

    override public func draw(in canvas: Canvas) {
        let t = theme
        let isOK = result == .ok
        var fill = isOK ? t.accent : t.control
        var mark = isOK ? t.onAccent : t.text
        fill = fill.mixed(with: isOK ? .black : t.text, isPressed ? 0.2 : isHovered ? 0.1 : 0)
        if !isEffectivelyEnabled {
            fill = fill.opacity(0.45)
            mark = mark.opacity(0.5)
        }
        let r = min(frame.width, frame.height) / 2
        let cx = frame.x + frame.width / 2, cy = frame.y + frame.height / 2
        canvas.fillCircle(x: cx, y: cy, radius: r, color: fill)
        if !isOK {
            canvas.strokeCircle(x: cx, y: cy, radius: r - 0.5, color: t.border, lineWidth: 1)
        }
        let line = max(1.5, r * 0.14)
        var path = Path()
        if isOK {
            let s = r * 0.42
            path.move(to: cx - s, cy + s * 0.05)
            path.line(to: cx - s * 0.3, cy + s * 0.72)
            path.line(to: cx + s, cy - s * 0.62)
        } else {
            let s = r * 0.34
            path.move(to: cx - s, cy - s); path.line(to: cx + s, cy + s)
            path.move(to: cx + s, cy - s); path.line(to: cx - s, cy + s)
        }
        canvas.stroke(path, color: mark, lineWidth: line, cap: .square)
    }

    override public var showsFocusRing: Bool { true }

    override public func pointerUp(x: Double, y: Double, inside: Bool) {
        if inside { dismissModal(result) }
    }

    override public func keyDown(_ key: Key) -> Bool {
        guard key == .space || key == .enter else { return false }
        dismissModal(result)
        return true
    }

    override public func prepare() {
        cornerRadius = diameter / 2  // the focus ring follows the circle
    }
}

/// Cancel (X) and OK (check mark) buttons in a row, for the bottom or top corner of a modal.
@MainActor
public final class DismissButtons: HStack {
    public let cancel: DismissButton
    public let ok: DismissButton

    public init(spacing: Double = 12, diameter: Double = 30) {
        cancel = DismissButton(.cancel, diameter: diameter)
        ok = DismissButton(.ok, diameter: diameter)
        super.init(spacing: spacing, children: [cancel, ok])
    }

    /// Disables the OK button whenever `condition` returns true (see `Node.disabled(when:)`).
    @discardableResult public func okDisabled(when condition: @escaping @MainActor () -> Bool) -> Self {
        ok.disabled(when: condition)
        return self
    }
}
