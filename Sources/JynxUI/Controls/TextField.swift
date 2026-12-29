import Jynx
import Observation

/// A layer for one line of editable text.
///
/// The click that gives it the keyboard selects everything; after that a click places the
/// caret and a double-click selects everything. Dragging, and Shift with a click or a caret
/// key, selects a range. Enter runs the action.
@Observable @MainActor
public final class TextFieldLayer<Model: AnyObject & Observable>: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement: any LayerPlacement = FillPlacement()
    private var editor = LineEditor()
    private var isFocused = false
    private var isCaretVisible = true
    private var width = 0.0
    /// The platform has a field of its own over this one, which does the editing. This only draws
    /// the text, scrolled as it is there.
    private var hasRealField = false
    private var realScroll = 0.0

    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let text: Binding<String>
    @ObservationIgnored private let placeholder: String
    @ObservationIgnored private let action: @MainActor (Model) -> Void

    /// Points of the text hidden to the left, to keep the caret in view.
    @ObservationIgnored private var hidden = 0.0
    @ObservationIgnored private var isShiftDown = false
    /// It has just been given the keyboard, and nothing has been done with it yet.
    @ObservationIgnored private var isFresh = false
    @ObservationIgnored private var press: (x: Double, isDragging: Bool, selectsAll: Bool)?
    @ObservationIgnored private var lastClick: (time: ContinuousClock.Instant, x: Double)?
    @ObservationIgnored private var blink: Task<Void, Never>?

    private var padding: EdgeInsets { context.layoutStyle().padding }

    public init(_ context: LayerContext<Model>, _ text: Binding<String>, placeholder: String, action: @escaping @MainActor (Model) -> Void) {
        self.context = context
        self.text = text
        self.placeholder = placeholder
        self.action = action
    }

    isolated deinit { blink?.cancel() }

    public func placed(size: Size, children: [Rect]) { width = size.width }

    // MARK: Input

    public var acceptsFocus: Bool { true }
    public var isTextInput: Bool { true }
    public var usesDrags: Bool { true }
    public var states: [StyleTag] { isFocused ? [.focused] : [] }

    public func textInputArea(in geometry: LayerGeometry) -> Rect? { isFocused && !hasRealField ? geometry.rect : nil }

    public func textFields(in geometry: LayerGeometry) -> [RealTextField] {
        if !hasRealField { hasRealField = true }
        let style = context.layoutStyle(), scale = 1 / geometry.scale
        var visible = geometry.rect
        if let shown = context.scroll?.area {
            let place = context.place()
            let corner = geometry.toPixels(x: shown.x - place.x, y: shown.y - place.y)
            let x0 = max(visible.x, corner.x), y0 = max(visible.y, corner.y)
            let x1 = min(visible.maxX, corner.x + shown.width * scale), y1 = min(visible.maxY, corner.y + shown.height * scale)
            visible = Rect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
        }
        return [RealTextField(
            id: ObjectIdentifier(self), area: geometry.rect, visible: visible, font: style.text.font, size: style.text.size * scale,
            padding: (padding.left * scale, padding.right * scale), text: text.get(), caretColor: style[TextFieldStyle.self].caret,
            edit: { [weak self] new in
                guard let self, new != text.get() else { return }
                text.set(new)
            },
            scroll: { [weak self] pixels in
                guard let self, pixels / scale != realScroll else { return }
                realScroll = pixels / scale
            })]
    }

    public func tookKeyboard() {
        isFresh = true
        editor.move(to: text.get().count)
    }

    public func handle(_ event: InputEvent) -> Bool {
        editor.clamp(to: text.get())
        switch event {
        case .focusGained:
            isFocused = true
        case .focusLost:
            isFocused = false
            isShiftDown = false
            press = nil
        case .pointerDown(let p) where p.button == .primary:
            pressed(at: p.x)
        case .pointerMove(let p):
            guard let start = press, start.isDragging || abs(p.x - start.x) >= 3 else { return true }  // ignore a shaky click
            press?.isDragging = true
            editor.move(to: index(at: p.x), extending: true)
        case .pointerUp(let p) where p.button == .primary:
            if let press, press.selectsAll, !press.isDragging { editor.selectAll(of: text.get()) }
            press = nil
        case .pointerExit:
            press = nil
            return false
        case .keyDown(let key, _):
            if key == .shiftLeft || key == .shiftRight { isShiftDown = true }
            isFresh = false
            if key == .enter || key == .numpadEnter {
                action(context.model)
            } else {
                guard edit({ $0.handle(key, shift: isShiftDown, in: &$1) }) else { return false }
            }
        case .keyUp(let key):
            if key == .shiftLeft || key == .shiftRight { isShiftDown = false }
            return false
        case .text(let typed):
            isFresh = false
            edit { $0.replace(with: typed, in: &$1) }
        case .edit(.paste(let pasted)):
            edit { $0.replace(with: pasted, in: &$1) }
        case .edit(let command):
            guard !editor.selection.isEmpty else { return true }  // leave the clipboard as it is
            Clipboard.write(editor.selectedText(in: text.get()))
            if command == .cut { edit { $0.replace(in: &$1) } }
        case .pointerDown, .pointerUp, .pointerEnter:
            return true
        default:
            return false
        }
        restartBlink()
        return true
    }

    private func pressed(at x: Double) {
        let now = ContinuousClock.now
        let isDouble = lastClick.map { now - $0.time <= .milliseconds(500) && abs(x - $0.x) <= 8 } ?? false
        lastClick = (now, x)
        if isDouble, !isShiftDown {
            press = nil  // moving during a double-click leaves everything selected
            editor.selectAll(of: text.get())
        } else {
            press = (x, isDragging: false, selectsAll: isFresh)
            editor.move(to: index(at: x), extending: isShiftDown && !isFresh)
        }
        isFresh = false
    }

    /// Edits a copy of the text, and stores it if it changed.
    @discardableResult
    private func edit<Result>(_ body: (inout LineEditor, inout String) -> Result) -> Result {
        let old = text.get()
        var new = old
        let result = body(&editor, &new)
        if new != old { text.set(new) }
        return result
    }

    private func textWidth(_ characters: ArraySlice<Character>) -> Double {
        let text = context.layoutStyle().text
        return text.font.width(of: String(characters), size: text.size)
    }

    /// The gap between characters nearest `x`.
    private func index(at x: Double) -> Int {
        let characters = Array(text.get()), target = x - padding.left + hidden
        return (0...characters.count).min {
            abs(textWidth(characters[..<$0]) - target) < abs(textWidth(characters[..<$1]) - target)
        } ?? 0
    }

    /// Shows the caret now, and starts its blinking over (only while focused).
    private func restartBlink() {
        isCaretVisible = true
        blink?.cancel()
        blink = nil
        guard isFocused, !hasRealField else { return }
        blink = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(530))
                guard let self, !Task.isCancelled else { return }
                self.isCaretVisible.toggle()
            }
        }
    }

    // MARK: Drawing

    public func draw(_ target: SharedDrawContext) {
        let style = context.style(states), values = style[TextFieldStyle.self], font = style.text.font
        let text = text.get(), characters = Array(text)
        var editor = editor
        editor.clamp(to: text)  // the model may have changed it
        let visible = width - padding.horizontal
        let caretX = textWidth(characters[..<editor.caret])
        hidden = min(max(hidden, caretX - visible + 2), caretX)
        hidden = hasRealField ? realScroll : max(0, min(hidden, textWidth(characters[...]) - visible + 2))

        let canvas = target.canvas, bounds = target.bounds
        canvas.drawBox(style, in: bounds)
        canvas.clip(x: padding.left - 1, y: 0, width: visible + 2, height: bounds.height)
        let x0 = padding.left - hidden, middle = bounds.height / 2, height = font.metrics(size: style.text.size).lineHeight
        let selection = editor.selection
        if isFocused, !hasRealField, !selection.isEmpty {
            let start = textWidth(characters[..<selection.lowerBound]), end = textWidth(characters[..<selection.upperBound])
            canvas.fillRect(x: x0 + start, y: middle - height / 2, width: end - start, height: height, color: style.dimmed(values.selection))
        }
        canvas.fillText(text.isEmpty ? placeholder : text, x: x0, y: middle, size: style.text.size,
                        color: style.dimmed(text.isEmpty ? values.placeholder : style.text.color), font: font, baseline: .middle)
        if isFocused, !hasRealField, isCaretVisible, selection.isEmpty {
            canvas.fillRect(x: x0 + caretX - 0.75, y: middle - height * 0.4, width: 1.5, height: height * 0.8, color: style.dimmed(values.caret))
        }
    }
}

extension UIElement {
    /// A field for one line of text, as wide as there is room for. Enter runs the action.
    public static func textField(_ text: ReferenceWritableKeyPath<Model, String>, placeholder: String = "",
                                 action: @escaping @MainActor (Model) -> Void = { _ in }) -> UIElement {
        UIElement(.textField, styled: { style in
            Box(width: Extent(min: 40, preferred: 180, stretch: Stretch()),
                height: Extent(min: style.text.font.metrics(size: style.text.size).lineHeight))
        }) { context in
            TextFieldLayer(context, context.binding(text), placeholder: placeholder, action: action)
        }
    }
}
