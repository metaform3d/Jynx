// Typing in the browser through a hidden <input>, so phones and tablets show their keyboard.
#if os(WASI)
import JavaScriptKit
import JynxCore

/// A transparent `<input>` that has the page's focus while the app takes text (a focused
/// `TextField`, or `AppContext.textInputArea`). A canvas can't bring up an on-screen keyboard;
/// a focused text input does, and the browser pans the page to keep it in view, so it sits over
/// the area where the text is.
///
/// What is typed into it becomes `.text` events, and deletions become Backspace presses. Soft
/// keyboards send few useful key events (Android sends "Unidentified" for every letter) and
/// compose words before committing them, so the input's value is compared with what was last
/// passed on: text after the common start is new, and characters missing from it were deleted.
/// When no composition is under way the value goes back to one space, so a Backspace always has
/// something to delete (and is seen) even when the app's field is already empty.
@MainActor
final class WebTextInput {
    let element: JSObject
    private let canvas: JSObject
    private let send: @MainActor (InputEvent) -> Void
    /// The focus was taken from the input: the user closed the keyboard, or clicked elsewhere in the page.
    private let onEnd: @MainActor () -> Void
    private var listeners: [JSClosure] = []
    /// Don't take the focus yet: the tap being handled can bring up the keyboard only at its `click`.
    var waitsForClick = false
    /// The value, as last passed on.
    private var mirror = WebTextInput.resting
    private var shownArea: Rect?
    /// What `copy` is putting on the clipboard, while it does.
    private var copying: String?
    private static let resting = " "

    init(canvas: JSObject, send: @escaping @MainActor (InputEvent) -> Void, onEnd: @escaping @MainActor () -> Void) {
        self.canvas = canvas
        self.send = send
        self.onEnd = onEnd
        let document = JSObject.global.document
        element = document.createElement("input").object!
        for (name, value) in [
            ("type", "text"), ("autocomplete", "off"), ("autocorrect", "off"), ("autocapitalize", "off"),
            ("spellcheck", "false"), ("enterkeyhint", "enter"), ("aria-hidden", "true"), ("tabindex", "-1"),
        ] {
            _ = element.setAttribute!(name, value)
        }
        // Invisible but focusable (not display:none or visibility:hidden, which can't take focus).
        // 16px text stops iOS zooming in on focus. Taps go through it to the canvas.
        element.style.object!.cssText = .string("""
            position: fixed; left: 0; top: 0; width: 1px; height: 1px; margin: 0; padding: 0; border: 0;
            opacity: 0; color: transparent; background: transparent; caret-color: transparent;
            font-size: 16px; outline: none; pointer-events: none; z-index: -1;
            """)
        element.value = .string(Self.resting)
        _ = document.body.appendChild(element)

        listen("input") { [unowned self] e in
            passOnChanges()
            if e.isComposing.boolean != true { rest() }
        }
        listen("compositionend") { [unowned self] _ in
            passOnChanges()
            rest()
        }
        listen("blur") { [unowned self] _ in
            // Not when `sync` did it. When the whole window loses the focus, the input is still
            // the page's focused element, and gets it back with the window.
            if shownArea != nil, !isFocused { onEnd() }
        }
        listen("copy") { [unowned self] e in
            guard let copying else { return }
            _ = e.clipboardData.setData("text/plain", copying)
            _ = e.preventDefault()
        }
    }

    /// Puts `text` on the clipboard. Browsers allow it only while handling the user's input.
    func copy(_ text: String) {
        if let clipboard = JSObject.global.navigator.clipboard.object {
            _ = clipboard.writeText!(text)
            return
        }
        // Pages not served over https (or from localhost) have no `navigator.clipboard`: have
        // the browser copy from this input, and swap in the text. It must have something selected.
        copying = text
        _ = element.focus!()
        _ = element.select!()
        _ = JSObject.global.document.execCommand("copy")
        copying = nil
        rest()
    }

    var isFocused: Bool { JSObject.global.document.activeElement.object == element }

    /// Focuses the input over `area` (app pixels) while there is one, and blurs it when there
    /// isn't. On iOS the keyboard only appears for a focus made while handling a tap, so this is
    /// called after every event as well as every frame.
    func sync(area: Rect?) {
        guard let area else {
            shownArea = nil
            if isFocused { _ = element.blur!() }
            return
        }
        if area != shownArea {
            shownArea = area
            // App pixels -> CSS pixels in the page.
            let box = canvas.getBoundingClientRect!()
            let pixels = canvas.width.number ?? 1
            let ratio = (box.width.number ?? 0) > 0 ? (box.width.number ?? 1) / max(1, pixels) : 1
            let style = element.style.object!
            style.left = .string("\((box.left.number ?? 0) + area.x * ratio)px")
            style.top = .string("\((box.top.number ?? 0) + area.y * ratio)px")
            style.width = .string("\(max(1, area.width * ratio))px")
            style.height = .string("\(max(1, area.height * ratio))px")
        }
        if !isFocused, !waitsForClick {
            rest()
            let options = JSObject.global.Object.function!.new()
            options["preventScroll"] = .boolean(false)  // let the browser bring it into view
            _ = element.focus!(options)
        }
    }

    /// Passes on how the value differs from `mirror`: Backspaces for what was removed from the
    /// end, then the new text.
    private func passOnChanges() {
        let value = Array(element.value.string ?? "")
        let old = Array(mirror)
        var common = 0
        while common < min(value.count, old.count), value[common] == old[common] { common += 1 }
        for _ in common..<old.count {
            send(.keyDown(.backspace))
            send(.keyUp(.backspace))
        }
        if common < value.count { send(.text(String(value[common...]))) }
        mirror = String(value)
    }

    /// Back to the resting value, with the caret at its end.
    private func rest() {
        mirror = Self.resting
        if element.value.string != Self.resting { element.value = .string(Self.resting) }
        let end = Double(Self.resting.count)
        _ = element.setSelectionRange!(end, end)
    }

    private func listen(_ type: String, _ handler: @escaping @MainActor (JSValue) -> Void) {
        let closure = JSClosure { args in
            let event = args.first ?? .undefined
            MainActor.assumeIsolated { handler(event) }
            return .undefined
        }
        listeners.append(closure)
        _ = element.addEventListener!(type, closure)
    }
}
#endif
