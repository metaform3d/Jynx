import Jynx
import Observation

/// A layer for one line of editable text.
///
/// The click that gives it the keyboard selects everything; after that a click places the
/// caret and a double-click selects everything. Dragging, and Shift with a click or a caret
/// key, selects a range. Enter runs the action.
@Observable @MainActor
public final class TextFieldLayer<Model: AnyObject & Observable>: PlaceableLayer {
    public var placement = LayerPlacement.fill
    private var editor = LineEditor()
    private var isFocused = false
    private var isCaretVisible = true
    private var width = 0.0

    @ObservationIgnored private let context: LayerContext<Model>
    @ObservationIgnored private let text: Binding<String>
    @ObservationIgnored private let placeholder: String
    @ObservationIgnored private let action: @MainActor (Model) -> Void
    @ObservationIgnored private let canvas: Canvas

    /// Points of the text hidden to the left, to keep the caret in view.
    @ObservationIgnored private var hidden = 0.0
    @ObservationIgnored private var isShiftDown = false
    /// It has just been given the keyboard, and nothing has been done with it yet.
    @ObservationIgnored private var isFresh = false
    @ObservationIgnored private var press: (x: Double, isDragging: Bool, selectsAll: Bool)?
    @ObservationIgnored private var lastClick: (time: ContinuousClock.Instant, x: Double)?
    @ObservationIgnored private var blink: Task<Void, Never>?

    static var font: Font { .default }
    static var fontSize: Double { 14 }
    static var padding: EdgeInsets { EdgeInsets(horizontal: 10, vertical: 7) }
    static var lineHeight: Double { font.metrics(size: fontSize).lineHeight }

    public init(_ context: LayerContext<Model>, _ text: Binding<String>, placeholder: String, action: @escaping @MainActor (Model) -> Void) {
        self.context = context
        self.text = text
        self.placeholder = placeholder
        self.action = action
        canvas = context.app.canvas
    }

    isolated deinit { blink?.cancel() }

    public func placed(size: Size, children: [Rect]) { width = size.width }

    // MARK: Input

    public var acceptsFocus: Bool { true }
    public var isTextInput: Bool { true }

    public func textInputArea(in geometry: LayerGeometry) -> Rect? { isFocused ? geometry.rect : nil }

    public func handle(_ event: InputEvent) -> Bool {
        editor.clamp(to: text.get())
        switch event {
        case .focusGained:
            isFocused = true
            isFresh = true
            editor.move(to: text.get().count)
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
        case .keyDown(let key):
            if key == .shiftLeft || key == .shiftRight { isShiftDown = true }
            isFresh = false
            if key == .enter {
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
        Self.font.width(of: String(characters), size: Self.fontSize)
    }

    /// The gap between characters nearest `x`.
    private func index(at x: Double) -> Int {
        let characters = Array(text.get()), target = x - Self.padding.left + hidden
        return (0...characters.count).min {
            abs(textWidth(characters[..<$0]) - target) < abs(textWidth(characters[..<$1]) - target)
        } ?? 0
    }

    /// Shows the caret now, and starts its blinking over (only while focused).
    private func restartBlink() {
        isCaretVisible = true
        blink?.cancel()
        blink = nil
        guard isFocused else { return }
        blink = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(530))
                guard let self, !Task.isCancelled else { return }
                self.isCaretVisible.toggle()
            }
        }
    }

    // MARK: Drawing

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        let state = context.state(), theme = state.theme
        let text = text.get(), characters = Array(text)
        var editor = editor
        editor.clamp(to: text)  // the model may have changed it
        let visible = width - Self.padding.horizontal
        let caretX = textWidth(characters[..<editor.caret])
        hidden = min(max(hidden, caretX - visible + 2), caretX)
        hidden = max(0, min(hidden, textWidth(characters[...]) - visible + 2))

        canvas.draw(frame, in: geometry) { bounds in
            let line = isFocused ? 2.0 : 1.0
            canvas.fillRoundedRect(x: 0, y: 0, width: bounds.width, height: bounds.height, radius: theme.cornerRadius, color: theme.surface)
            canvas.strokeRoundedRect(x: line / 2, y: line / 2, width: bounds.width - line, height: bounds.height - line,
                                     radius: theme.cornerRadius, color: isFocused ? theme.accent : theme.border, lineWidth: line)
            canvas.clip(x: Self.padding.left - 1, y: 0, width: visible + 2, height: bounds.height)
            let x0 = Self.padding.left - hidden, middle = bounds.height / 2, height = Self.lineHeight
            let selection = editor.selection
            if isFocused, !selection.isEmpty {
                let start = textWidth(characters[..<selection.lowerBound]), end = textWidth(characters[..<selection.upperBound])
                canvas.fillRect(x: x0 + start, y: middle - height / 2, width: end - start, height: height, color: theme.accent.opacity(0.3))
            }
            canvas.fillText(text.isEmpty ? placeholder : text, x: x0, y: middle, size: Self.fontSize,
                            color: state.dimmed(text.isEmpty ? theme.mutedText : theme.text), font: Self.font, baseline: .middle)
            if isFocused, isCaretVisible, selection.isEmpty {
                canvas.fillRect(x: x0 + caretX - 0.75, y: middle - height * 0.4, width: 1.5, height: height * 0.8, color: theme.accent)
            }
        }
    }
}

extension UIElement {
    /// A field for one line of text, as wide as there is room for. Enter runs the action.
    public static func textField(_ text: ReferenceWritableKeyPath<Model, String>, placeholder: String = "",
                                 action: @escaping @MainActor (Model) -> Void = { _ in }) -> UIElement {
        typealias Field = TextFieldLayer<Model>
        return UIElement(Box(width: Extent(min: 60, preferred: 200, stretch: Stretch()),
                             height: Extent(min: Field.lineHeight + Field.padding.vertical))) { context in
            TextFieldLayer(context, context.binding(text), placeholder: placeholder, action: action)
        }
    }
}
