// The browser's own text fields over the app's, on phones and tablets.
#if os(WASI)
import JavaScriptKit
import Jynx2D
import JynxCore

/// Keeps an `<input>` over each text field of the app (see `RealTextField`). It takes the touches, so
/// iOS and Android edit it as any other field. Its text is transparent, over the text that the app draws.
@MainActor
final class WebTextFields {
    /// iOS zooms the page in on a field with smaller text, so that is made this size, and scaled down.
    private static let smallestText = 16.0

    @MainActor
    private final class Input {
        let element: JSObject
        var field: RealTextField
        var style = ""
        var order = 0
        var isComposing = false
        var listeners: [JSClosure] = []
        init(_ element: JSObject, _ field: RealTextField) {
            self.element = element
            self.field = field
        }
    }

    private let canvas: JSObject
    /// Holds the inputs, at a corner of the page. They are placed from there, so that they scroll with
    /// the canvas: iOS scrolls the page to show a field, and must not find that this moves it.
    private let holder: JSObject
    /// Something changed in one of the fields that the app may respond to.
    private let onChange: @MainActor () -> Void
    /// The user closed the keyboard, or went somewhere else in the page.
    private let onEnd: @MainActor () -> Void
    private var inputs: [ObjectIdentifier: Input] = [:]
    private var fonts: [ObjectIdentifier: String] = [:]
    /// Focus is being moved by `sync`, not the user.
    private var isSyncing = false
    private var watching: JSClosure?
    private var isWatching = false

    init(canvas: JSObject, onChange: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) {
        self.canvas = canvas
        let document = JSObject.global.document
        holder = document.createElement("div").object!
        holder.style.object!.cssText = .string("position: absolute; left: 0; top: 0; width: 0; height: 0;")
        _ = document.body.appendChild(holder)
        self.onChange = onChange
        self.onEnd = onEnd
        watching = JSClosure { [unowned self] _ in
            MainActor.assumeIsolated { watch() }
            return .undefined
        }
    }

    private var active: JSObject? { JSObject.global.document.activeElement.object }

    /// Whether `element` is one of the inputs.
    func contains(_ element: JSObject?) -> Bool {
        guard let element else { return false }
        return inputs.values.contains { $0.element == element }
    }
    var isFocused: Bool { contains(active) }

    /// Puts an input over each of `fields`, and takes away the others.
    func sync(_ fields: [RealTextField]) {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let ids = Set(fields.map(\.id))
        for (id, input) in inputs where !ids.contains(id) {
            inputs[id] = nil
            _ = input.element.remove!()
        }
        guard !fields.isEmpty else { return }
        // App pixels -> CSS pixels in the page.
        let box = canvas.getBoundingClientRect!(), corner = holder.getBoundingClientRect!()
        let left = (box.left.number ?? 0) - (corner.left.number ?? 0), top = (box.top.number ?? 0) - (corner.top.number ?? 0)
        let ratio = (box.width.number ?? 0) / max(1, canvas.width.number ?? 1)
        for (index, field) in fields.enumerated() {
            let input = inputs[field.id] ?? make(field)
            input.field = field
            if input.order != index + 1 {  // for the arrows over the keyboard, which go from field to field
                input.order = index + 1
                _ = input.element.setAttribute!("tabindex", "\(index + 1)")
            }
            place(input, left: left, top: top, ratio: ratio)
            // The app may have changed the text itself. Not in the middle of a composed word.
            if !input.isComposing, input.element.value.string != field.text { input.element.value = .string(field.text) }
        }
        let now = active
        for input in inputs.values where !input.field.isFocused && input.element == now { _ = input.element.blur!() }
        for input in inputs.values where input.field.isFocused && input.element != now { _ = input.element.focus!() }
    }

    private func place(_ input: Input, left: Double, top: Double, ratio: Double) {
        let field = input.field, area = field.area, visible = field.visible
        let size = field.size * ratio, scale = min(1, size / Self.smallestText)
        guard scale > 0 else { return }
        func css(_ pixels: Double) -> String { "\((pixels * ratio / scale * 1000).rounded() / 1000)px" }
        func place(_ value: Double) -> String { "\((value * 1000).rounded() / 1000)px" }
        let isVisible = visible.width > 0 && visible.height > 0
        let isCut = visible != area
        let c = field.caretColor
        func byte(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        // `visibility`, not `display`: a field that is scrolled out of view while typing keeps its keyboard.
        let style = """
            position: absolute; box-sizing: border-box; margin: 0; border: 0; outline: none; border-radius: 0; background: transparent; \
            -webkit-appearance: none; appearance: none; color: transparent; -webkit-text-fill-color: transparent; \
            font-variant-ligatures: none; letter-spacing: 0; transform-origin: 0 0; \
            caret-color: rgb(\(byte(Double(c.r))) \(byte(Double(c.g))) \(byte(Double(c.b)))); font: \(place(size / scale)) \(fontName(field.font)); \
            left: \(place(left + area.x * ratio)); top: \(place(top + area.y * ratio)); width: \(css(area.width)); height: \(css(area.height)); \
            padding: 0 \(css(field.padding.right)) 0 \(css(field.padding.left)); transform: scale(\(scale)); \
            \(isVisible ? "" : "opacity: 0; pointer-events: none;") \
            \(isCut && isVisible ? "clip-path: inset(\(css(visible.y - area.y)) \(css(area.maxX - visible.maxX)) \(css(area.maxY - visible.maxY)) \(css(visible.x - area.x)));" : "")
            """
        if style != input.style {
            input.style = style
            input.element.style.object!.cssText = .string(style)
        }
    }

    /// The name of `font` in the page, where it is added the first time.
    private func fontName(_ font: Font) -> String {
        if let name = fonts[ObjectIdentifier(font)] { return name }
        let name = "jynx-font-\(fonts.count)"
        fonts[ObjectIdentifier(font)] = name
        let face = JSObject.global.FontFace.function!.new(name, JSTypedArray<UInt8>(buffer: font.file).jsValue)
        _ = JSObject.global.document.fonts.add(face)
        _ = face.load!()
        return name
    }

    private func make(_ field: RealTextField) -> Input {
        let document = JSObject.global.document
        let element = document.createElement("input").object!
        for (name, value) in [("type", "text"), ("autocomplete", "off"), ("autocapitalize", "sentences"), ("enterkeyhint", "enter")] {
            _ = element.setAttribute!(name, value)
        }
        element.value = .string(field.text)
        let input = Input(element, field)
        inputs[field.id] = input
        func listen(_ type: String, _ handler: @escaping @MainActor (Input) -> Void) {
            let closure = JSClosure { [weak input] _ in
                MainActor.assumeIsolated { if let input { handler(input) } }
                return .undefined
            }
            input.listeners.append(closure)
            _ = element.addEventListener!(type, closure)
        }
        listen("focus") { [unowned self] input in
            startWatching()
            guard !isSyncing else { return }
            input.field.focus()
            onChange()
        }
        listen("blur") { [unowned self] input in
            guard !isSyncing else { return }
            follow(input)
            onEnd()
        }
        listen("compositionstart") { $0.isComposing = true }
        listen("compositionend") { $0.isComposing = false }
        listen("input") { [unowned self] input in
            input.field.edit(input.element.value.string ?? "")
            follow(input)
            onChange()
        }
        _ = holder.appendChild!(element)
        return input
    }

    // The browser scrolls a long line in the field by itself, and Safari has no event for that.

    private func follow(_ input: Input) {
        let field = input.field
        guard let scroll = input.element.scrollLeft.number, let width = input.element.offsetWidth.number, width > 0 else { return }
        field.scroll(scroll * field.area.width / width)
    }

    private func startWatching() {
        guard !isWatching else { return }
        isWatching = true
        _ = JSObject.global.requestAnimationFrame!(watching!)
    }

    /// Once for each display of the page, while a field has the focus.
    private func watch() {
        let now = active
        for input in inputs.values { follow(input) }
        if contains(now) { _ = JSObject.global.requestAnimationFrame!(watching!) } else { isWatching = false }
    }
}
#endif
