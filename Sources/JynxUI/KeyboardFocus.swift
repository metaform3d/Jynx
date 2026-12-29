import Jynx
import Observation

/// An element around the control with the keyboard used a key.
struct KeyUse {
    /// The control to go to if that removed the current one.
    var successor: HostLayer?
}

/// Which control in one live UI has the keyboard, and how that changes:
/// - Tab and Shift-Tab go through the controls in the order they are described, skipping
///   those that are hidden or disabled. What the next one is in scrolls to show it.
/// - A click gives the keyboard to something that edits text or is an app, and to nothing else.
///   Clicking another control takes it away from a control that isn't one of those.
/// - A key that the control has no use for goes to the elements around it, innermost first. If
///   that removes the control (Delete, in a list), the one like it in the next row takes over.
/// - Escape cancels a drag, if there is one. If not, it takes the keyboard from an app that has no
///   use for it.
/// - In an app inside another one, Tab after the last control leaves the app.
/// - `.startsFocused()` says what has it at first. Without that, nothing does.
@Observable @MainActor
final class KeyboardFocus {
    @ObservationIgnored private(set) weak var current: HostLayer?
    /// The control to draw a ring around: the current one, if it doesn't show it has the keyboard itself.
    private(set) var ringed: ObjectIdentifier?

    /// Every control's layer, in order. Set by the layout.
    @ObservationIgnored var findControls: @MainActor () -> [HostLayer] = { [] }
    /// Scrolls what the control is in, to show it. Set by the layout.
    @ObservationIgnored var reveal: @MainActor (HostLayer) -> Void = { _ in }
    /// Offers a key to the elements around the control. Set by the layout. Returns nil if none used it.
    @ObservationIgnored var passOn: @MainActor (Key, HostLayer) -> KeyUse? = { _, _ in nil }
    /// Takes the keyboard if the next layout doesn't have the current control any more.
    @ObservationIgnored private weak var successor: HostLayer?
    /// Set when the UI is shown.
    @ObservationIgnored var drawRing: @MainActor (SharedDrawContext) -> Void = { _ in }
    /// Whether the UI has the keyboard, in the app and the window.
    @ObservationIgnored private var isActive = false
    /// Whether the UI's app is inside another one.
    @ObservationIgnored var isEmbedded = false
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isShiftDown = false

    /// Whether there is anything to give the keyboard to, now or later: before the first
    /// layout nothing is shown, but the UI should already have the app's keyboard.
    var hasControls: Bool { findControls().contains(where: \.layer.acceptsFocus) }

    /// Cancels the drag of a control that uses one. Returns false if there is none.
    func cancelDrag() -> Bool {
        let dragged = findControls().filter(\.isUsingDrag)
        for host in dragged { host.cancelPress() }
        return !dragged.isEmpty
    }

    /// After each layout: takes the keyboard from a control that is now hidden, and gives it to
    /// the one that starts with it.
    func layoutChanged() {
        if let successor {
            self.successor = nil
            if successor.canTakeFocus, !findControls().contains(where: { $0 === current }) {
                move(to: successor)
                reveal(successor)
            }
        }
        if let current, !current.isShown { move(to: nil) }
        if current == nil, ringed != nil { updateRing() }  // the control was removed
        guard !hasStarted else { return }
        hasStarted = true
        guard let first = findControls().first(where: { $0.startsFocused && $0.canTakeFocus }) else { return }
        // On a phone, a field waits for a tap: only that brings up the keyboard.
        if !(first.layer.isTextInput && OnScreenKeyboard.isLikely) { move(to: first) }
    }

    /// The user closed the on-screen keyboard.
    func endTextInput() {
        guard let current else { return }
        if current.layer.isTextInput { move(to: nil) } else { current.layer.endTextInput() }
    }

    /// The UI is gone from the screen. If it comes back, it starts again.
    func reset() {
        move(to: nil)
        hasStarted = false
        isShiftDown = false
    }

    /// The pointer was pressed on `host`.
    func pressed(on host: HostLayer) {
        if host.layer.takesKeyboardWhenClicked {
            move(to: host)
        } else if let current, !current.layer.takesKeyboardWhenClicked {
            move(to: nil)
        }
    }

    func move(to host: HostLayer?) {
        guard host !== current else { return }
        let old = current
        current = host
        host?.layer.tookKeyboard()
        if isActive {
            _ = old?.sendKeyboard(.focusLost)
            _ = host?.sendKeyboard(.focusGained)
        }
        updateRing()
    }

    /// A keyboard event for the UI. Returns false if nothing used it.
    func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .focusGained, .focusLost:
            if case .focusGained = event { isActive = true } else { isActive = false }
            isShiftDown = false
            _ = current?.sendKeyboard(event)
            updateRing()
            return true
        case .keyDown(.escape, _) where cancelDrag(): return true
        case .keyDown(.shiftLeft, _), .keyDown(.shiftRight, _): isShiftDown = true
        case .keyUp(.shiftLeft), .keyUp(.shiftRight): isShiftDown = false
        default: break
        }
        if let current, current.isShown, current.sendKeyboard(event) { return true }
        guard case .keyDown(let key, _) = event else { return false }
        if let current, current.isShown, let use = passOn(key, current) {
            successor = use.successor
            return true
        }
        if key == .escape, let layer = current?.layer, layer.takesKeyboardWhenClicked, !layer.isTextInput {
            move(to: nil)
            return true
        }
        guard key == .tab else { return false }
        return moveToNext(backward: isShiftDown)
    }

    private func moveToNext(backward: Bool) -> Bool {
        let controls = findControls()
        let order = backward ? controls.reversed() : controls
        // Those after the current one, then around from the start.
        let start = order.firstIndex { $0 === current }.map { $0 + 1 } ?? 0
        guard let next = (order[start...] + (isEmbedded ? [] : order[..<start])).first(where: \.canTakeFocus) else {
            if isEmbedded { move(to: nil) }
            return false
        }
        move(to: next)
        reveal(next)
        return true
    }

    private func updateRing() {
        let new = current.flatMap { isActive && !$0.layer.isTextInput ? ObjectIdentifier($0) : nil }
        if new != ringed { ringed = new }
    }
}

extension UIElement {
    /// The first control in the element that can have the keyboard has it when the UI is first
    /// shown (for a modal, each time it is shown). On a phone or tablet a text field doesn't, as the
    /// on-screen keyboard only comes up for a tap.
    public func startsFocused() -> UIElement {
        var element = UIElement(Border(.zero), [self])
        element.canStartFocused = true
        return element
    }
}
