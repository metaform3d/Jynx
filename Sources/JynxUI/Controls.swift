import Jynx2D
import JynxCore

// MARK: - Label

/// Text. Static (`Label("Hi")`) or bound (`Label { "\(model.count) left" }`: the closure is
/// re-read before each layout, and changes to `@Observable` state it reads update the label).
@MainActor
open class Label: Node {
    private let source: @MainActor () -> String
    private var colorSource: (@MainActor (Theme) -> Color)?
    /// The text as of the last layout.
    public private(set) var text = ""
    public var font: Font? { didSet { setNeedsLayout() } }
    public var fontSize: Double? { didSet { setNeedsLayout() } }
    public var color: Color? { didSet { setNeedsDisplay() } }
    public var textAlign: TextAlign = .left { didSet { setNeedsDisplay() } }
    /// Break lines at spaces to fit the width.
    public var wraps = false { didSet { setNeedsLayout() } }
    private var lines: [String] = []

    public init(_ text: String) {
        source = { text }
        super.init()
    }

    public init(_ text: @escaping @MainActor () -> String) {
        source = text
        super.init()
    }

    var resolvedFont: Font { font ?? theme.font }
    var resolvedSize: Double { fontSize ?? theme.fontSize }

    override open func prepare() {
        text = source()
        if let colorSource { color = colorSource(theme) }
    }

    override open func measureContent(_ available: Size) -> Size {
        let lines = layoutLines(width: available.width)
        let font = resolvedFont, size = resolvedSize
        let widest = lines.map { font.width(of: $0, size: size) }.max() ?? 0
        return Size(width: wraps ? min(widest, available.width) : widest,
                    height: Double(max(1, lines.count)) * font.metrics(size: size).lineHeight)
    }

    override open func layoutChildren(in bounds: Rect) {
        lines = layoutLines(width: bounds.width)
        super.layoutChildren(in: bounds)
    }

    private func layoutLines(width: Double) -> [String] {
        let paragraphs = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard wraps, width.isFinite else { return paragraphs }
        let font = resolvedFont, size = resolvedSize
        var result: [String] = []
        for paragraph in paragraphs {
            var line = ""
            for word in paragraph.split(separator: " ", omittingEmptySubsequences: false) {
                let candidate = line.isEmpty ? String(word) : line + " " + word
                if !line.isEmpty && font.width(of: candidate, size: size) > width {
                    result.append(line)
                    line = String(word)
                } else {
                    line = candidate
                }
            }
            result.append(line)
        }
        return result
    }

    override open func draw(in canvas: Canvas) {
        let bounds = frame.inset(by: padding)
        let font = resolvedFont, size = resolvedSize
        let m = font.metrics(size: size)
        var y = bounds.y + max(0, (bounds.height - Double(lines.count) * m.lineHeight) / 2)
        let x: Double
        switch textAlign {
        case .left: x = bounds.x
        case .center: x = bounds.x + bounds.width / 2
        case .right: x = bounds.maxX
        }
        let color = isEffectivelyEnabled ? (color ?? theme.text) : (color ?? theme.text).opacity(0.45)
        for line in lines {
            canvas.fillText(line, x: x, y: y + (m.lineHeight - m.ascent - m.descent) / 2, size: size,
                            color: color, font: font, align: textAlign, baseline: .top)
            y += m.lineHeight
        }
    }
}

extension Label {
    @discardableResult public func font(size: Double) -> Self { fontSize = size; return self }
    @discardableResult public func font(_ font: Font, size: Double? = nil) -> Self {
        self.font = font
        if let size { fontSize = size }
        return self
    }
    @discardableResult public func foreground(_ color: Color) -> Self { self.color = color; return self }
    /// A theme colour, e.g. `.foreground(\.mutedText)`: it follows theme changes.
    @discardableResult public func foreground(_ color: KeyPath<Theme, Color>) -> Self {
        colorSource = { $0[keyPath: color] }; setNeedsLayout(); return self
    }
    /// A colour re-read before each layout (and when the theme changes), e.g.
    /// `.foreground { theme in item.done ? theme.mutedText : theme.text }`.
    @discardableResult public func foreground(_ color: @escaping @MainActor (Theme) -> Color) -> Self {
        colorSource = color; setNeedsLayout(); return self
    }
    @discardableResult public func textAlign(_ align: TextAlign) -> Self { textAlign = align; return self }
    @discardableResult public func wrap(_ wraps: Bool = true) -> Self { self.wraps = wraps; return self }
}

// MARK: - Button

public enum ButtonStyle: Sendable {
    /// Filled with the accent colour.
    case primary
    /// Neutral fill with a border.
    case secondary
    /// Text only, highlighted on hover.
    case plain
}

/// Runs `action` when clicked, or on Space/Enter while focused.
@MainActor
open class Button: Node {
    private let titleSource: @MainActor () -> String
    public private(set) var title = ""
    public var style: ButtonStyle { didSet { setNeedsDisplay() } }
    public var action: @MainActor () -> Void

    public convenience init(_ title: String, style: ButtonStyle = .primary, action: @escaping @MainActor () -> Void) {
        self.init(title: { title }, style: style, action: action)
    }

    public init(title: @escaping @MainActor () -> String, style: ButtonStyle = .primary, action: @escaping @MainActor () -> Void) {
        titleSource = title; self.style = style; self.action = action
        super.init()
        padding = EdgeInsets(horizontal: 14, vertical: 7)
        cornerRadius = 6
    }

    override open var isInteractive: Bool { true }
    override open var acceptsFocus: Bool { true }

    override open func prepare() { title = titleSource() }

    override open func measureContent(_ available: Size) -> Size {
        Size(width: theme.font.width(of: title, size: theme.fontSize),
             height: theme.font.metrics(size: theme.fontSize).lineHeight)
    }

    override open func draw(in canvas: Canvas) {
        let t = theme
        let enabled = isEffectivelyEnabled
        var fill: Color?
        var text: Color
        var border: Color?
        switch style {
        case .primary:
            fill = t.accent.mixed(with: .black, isPressed ? 0.2 : isHovered ? 0.1 : 0)
            text = t.onAccent
        case .secondary:
            fill = t.control.mixed(with: t.text, isPressed ? 0.16 : isHovered ? 0.08 : 0)
            text = t.text
            border = t.border
        case .plain:
            fill = isPressed ? t.control.mixed(with: t.text, 0.1) : isHovered ? t.control : nil
            text = t.accent
        }
        if !enabled {
            fill = fill?.opacity(0.45)
            text = text.opacity(0.5)
        }
        if let fill {
            canvas.fillRoundedRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height, radius: cornerRadius, color: fill)
        }
        if let border {
            canvas.strokeRoundedRect(x: frame.x + 0.5, y: frame.y + 0.5, width: frame.width - 1, height: frame.height - 1,
                                     radius: cornerRadius, color: border, lineWidth: 1)
        }
        canvas.fillText(title, x: frame.x + frame.width / 2, y: frame.y + frame.height / 2, size: t.fontSize,
                        color: text, font: t.font, align: .center, baseline: .middle)
    }

    override open func pointerUp(x: Double, y: Double, inside: Bool) {
        if inside { action() }
    }

    override open func keyDown(_ key: Key) -> Bool {
        guard key == .space || key == .enter else { return false }
        action()
        return true
    }
}

// MARK: - Toggle

public enum ToggleStyle: Sendable {
    case checkbox
    case `switch`
}

/// A checkbox or switch bound to a Bool, with an optional title (clicking it toggles too).
@MainActor
open class Toggle: Node {
    public let isOn: Binding<Bool>
    public var title: String? { didSet { setNeedsLayout() } }
    public var style: ToggleStyle { didSet { setNeedsLayout() } }

    public init(_ title: String? = nil, isOn: Binding<Bool>, style: ToggleStyle = .checkbox) {
        self.isOn = isOn; self.title = title; self.style = style
        super.init()
        cornerRadius = 4
    }

    override open var isInteractive: Bool { true }
    override open var acceptsFocus: Bool { true }

    private var controlSize: Size { style == .checkbox ? Size(width: 18, height: 18) : Size(width: 36, height: 20) }

    override open func measureContent(_ available: Size) -> Size {
        let c = controlSize
        guard let title, !title.isEmpty else { return c }
        return Size(width: c.width + 8 + theme.font.width(of: title, size: theme.fontSize),
                    height: max(c.height, theme.font.metrics(size: theme.fontSize).lineHeight))
    }

    override open func draw(in canvas: Canvas) {
        let t = theme
        let on = isOn.get()
        let c = controlSize
        let x = frame.x + padding.left, y = frame.y + (frame.height - c.height) / 2
        let dim = isEffectivelyEnabled ? 1.0 : 0.45
        switch style {
        case .checkbox:
            if on {
                canvas.fillRoundedRect(x: x, y: y, width: c.width, height: c.height, radius: 4,
                                       color: t.accent.mixed(with: .black, isPressed ? 0.15 : 0).opacity(dim))
                var check = Path()
                check.move(to: x + 4.5, y + 9.5)
                check.line(to: x + 7.5, y + 12.5)
                check.line(to: x + 13.5, y + 5.5)
                canvas.stroke(check, color: t.onAccent.opacity(dim), lineWidth: 2)
            } else {
                canvas.fillRoundedRect(x: x, y: y, width: c.width, height: c.height, radius: 4, color: t.surface)
                canvas.strokeRoundedRect(x: x + 0.5, y: y + 0.5, width: c.width - 1, height: c.height - 1, radius: 4,
                                         color: (isHovered ? t.accent : t.border).opacity(dim), lineWidth: 1.5)
            }
        case .switch:
            let track = on ? t.accent : t.control.mixed(with: t.text, isHovered ? 0.12 : 0.06)
            canvas.fillRoundedRect(x: x, y: y, width: c.width, height: c.height, radius: c.height / 2, color: track.opacity(dim))
            let knobX = on ? x + c.width - c.height / 2 : x + c.height / 2
            canvas.fillCircle(x: knobX, y: y + c.height / 2, radius: c.height / 2 - 2.5, color: Color.white.opacity(dim))
        }
        if let title {
            canvas.fillText(title, x: x + c.width + 8, y: frame.y + frame.height / 2, size: t.fontSize,
                            color: t.text.opacity(dim), font: t.font, baseline: .middle)
        }
    }

    override open func pointerUp(x: Double, y: Double, inside: Bool) {
        if inside { isOn.set(!isOn.get()) }
    }

    override open func keyDown(_ key: Key) -> Bool {
        guard key == .space || key == .enter else { return false }
        isOn.set(!isOn.get())
        return true
    }
}

// MARK: - Slider

/// Picks a number in `range` by dragging, clicking, or arrow keys while focused.
@MainActor
open class Slider: Node {
    public let value: Binding<Double>
    public var range: ClosedRange<Double>
    /// Values snap to multiples of this (from the range's start), if set.
    public var step: Double?
    private let thumbRadius = 8.0

    public init(value: Binding<Double>, in range: ClosedRange<Double> = 0...1, step: Double? = nil) {
        self.value = value; self.range = range; self.step = step
        super.init()
        cornerRadius = 10
    }

    override open var isInteractive: Bool { true }
    override open var acceptsFocus: Bool { true }

    override open func measureContent(_ available: Size) -> Size {
        Size(width: available.width.isFinite ? min(available.width, 160) : 160, height: 20)
    }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((value.get() - range.lowerBound) / span, 0), 1) : 0
    }

    private func set(fraction f: Double) {
        var v = range.lowerBound + min(max(f, 0), 1) * (range.upperBound - range.lowerBound)
        if let step, step > 0 { v = range.lowerBound + ((v - range.lowerBound) / step).rounded() * step }
        v = min(max(v, range.lowerBound), range.upperBound)
        if v != value.get() { value.set(v) }
    }

    override open func draw(in canvas: Canvas) {
        let t = theme
        let dim = isEffectivelyEnabled ? 1.0 : 0.45
        let x0 = frame.x + thumbRadius, x1 = frame.maxX - thumbRadius, cy = frame.y + frame.height / 2
        let tx = x0 + (x1 - x0) * fraction
        canvas.fillRoundedRect(x: x0, y: cy - 2, width: x1 - x0, height: 4, radius: 2, color: t.control.mixed(with: t.text, 0.08))
        canvas.fillRoundedRect(x: x0, y: cy - 2, width: tx - x0, height: 4, radius: 2, color: t.accent.opacity(dim))
        if isHovered || isPressed {
            canvas.fillCircle(x: tx, y: cy, radius: thumbRadius + 4, color: t.accent.opacity(0.15))
        }
        canvas.fillCircle(x: tx, y: cy, radius: thumbRadius, color: t.surface)
        canvas.strokeCircle(x: tx, y: cy, radius: thumbRadius - 0.75, color: t.accent.opacity(dim), lineWidth: 1.5)
    }

    override open func pointerDown(x: Double, y: Double) { drag(to: x) }
    override open func pointerDragged(x: Double, y: Double) { drag(to: x) }

    private func drag(to x: Double) {
        let width = frame.width - 2 * thumbRadius
        guard width > 0 else { return }
        set(fraction: (x - thumbRadius) / width)
    }

    override open func keyDown(_ key: Key) -> Bool {
        let span = range.upperBound - range.lowerBound
        let delta = step.map { $0 / span } ?? 0.05
        switch key {
        case .arrowLeft, .arrowDown: set(fraction: fraction - delta)
        case .arrowRight, .arrowUp: set(fraction: fraction + delta)
        case .home: set(fraction: 0)
        case .end: set(fraction: 1)
        default: return false
        }
        return true
    }
}

// MARK: - Choice

public enum ChoiceStyle: Sendable {
    /// A row of joined segments, the chosen one filled.
    case segmented
    /// A column of radio buttons with their titles.
    case radio
}

/// Picks one of several options. Click an option, or use the arrow keys (and Home/End) while
/// focused. Three ways to bind it:
///
///     Choice(["Low", "Medium", "High"], selection: Binding(model, \.quality))   // Int index
///     Choice([("Fast", Speed.fast), ("Slow", .slow)], selection: Binding(model, \.speed))
///     Choice(selection: Binding(model, \.shape))   // every case of a CaseIterable enum
///
/// A selection that matches no option shows nothing chosen.
@MainActor
open class Choice: Node {
    public var titles: [String] { didSet { setNeedsLayout() } }
    /// The chosen option's index (outside `titles.indices`: none).
    public let selection: Binding<Int>
    public var style: ChoiceStyle { didSet { setNeedsLayout() } }
    /// Option under the pointer, and option the press started on.
    private var hoverIndex: Int?
    private var pressIndex: Int?

    private let segmentPadding = EdgeInsets(horizontal: 12, vertical: 6)
    private let radioSize = 18.0
    private let radioGap = 8.0
    private let rowSpacing = 6.0

    public init(_ titles: [String], selection: Binding<Int>, style: ChoiceStyle = .segmented) {
        self.titles = titles; self.selection = selection; self.style = style
        super.init()
        cornerRadius = 6
    }

    /// Options paired with the values they stand for.
    public convenience init<T: Equatable>(_ options: [(String, T)], selection: Binding<T>,
                                          style: ChoiceStyle = .segmented) {
        let values = options.map(\.1)
        self.init(options.map(\.0), selection: Binding(
            get: { values.firstIndex(of: selection.get()) ?? -1 },
            set: { if values.indices.contains($0) { selection.set(values[$0]) } }), style: style)
    }

    /// One option per case of an enum, titled by `title` (by default, the case's description).
    public convenience init<T: CaseIterable & Equatable>(selection: Binding<T>, style: ChoiceStyle = .segmented,
                                                         title: (T) -> String = { String(describing: $0) }) {
        self.init(T.allCases.map { (title($0), $0) }, selection: selection, style: style)
    }

    override open var isInteractive: Bool { true }
    override open var acceptsFocus: Bool { true }

    private var lineHeight: Double { theme.font.metrics(size: theme.fontSize).lineHeight }
    private var segmentHeight: Double { lineHeight + segmentPadding.vertical }
    private var rowHeight: Double { max(radioSize, lineHeight) }

    override open func measureContent(_ available: Size) -> Size {
        let widths = titles.map { theme.font.width(of: $0, size: theme.fontSize) }
        let widest = widths.max() ?? 0
        switch style {
        case .segmented:
            // Equal segments, each as wide as the widest title needs.
            return Size(width: (widest + segmentPadding.horizontal) * Double(titles.count), height: segmentHeight)
        case .radio:
            let n = Double(titles.count)
            return Size(width: titles.isEmpty ? 0 : radioSize + radioGap + widest,
                        height: n * rowHeight + max(0, n - 1) * rowSpacing)
        }
    }

    /// Option `i`'s rect, in root coordinates.
    private func optionRect(_ i: Int) -> Rect {
        let b = frame.inset(by: padding)
        switch style {
        case .segmented:
            let w = b.width / Double(max(1, titles.count))
            return Rect(x: b.x + Double(i) * w, y: b.y, width: w, height: b.height)
        case .radio:
            return Rect(x: b.x, y: b.y + Double(i) * (rowHeight + rowSpacing), width: b.width, height: rowHeight)
        }
    }

    /// The option at a point in the node's own coordinates.
    private func option(atX x: Double, y: Double) -> Int? {
        titles.indices.first { optionRect($0).contains(x: frame.x + x, y: frame.y + y) }
    }

    override open func draw(in canvas: Canvas) {
        let t = theme
        let chosen = selection.get()
        let dim = isEffectivelyEnabled ? 1.0 : 0.45
        switch style {
        case .segmented:
            canvas.fillRoundedRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height,
                                   radius: cornerRadius, color: t.control.opacity(dim))
            for i in titles.indices {
                let r = optionRect(i)
                let on = i == chosen
                if on {
                    canvas.fillRoundedRect(x: r.x + 2, y: r.y + 2, width: r.width - 4, height: r.height - 4,
                                           radius: max(0, cornerRadius - 2),
                                           color: t.accent.mixed(with: .black, pressIndex == i ? 0.15 : 0).opacity(dim))
                } else if hoverIndex == i || pressIndex == i {
                    canvas.fillRoundedRect(x: r.x + 2, y: r.y + 2, width: r.width - 4, height: r.height - 4,
                                           radius: max(0, cornerRadius - 2),
                                           color: t.control.mixed(with: t.text, pressIndex == i ? 0.14 : 0.07).opacity(dim))
                } else if i > 0, i - 1 != chosen, i != chosen {
                    canvas.fillRect(x: r.x - 0.5, y: r.y + 6, width: 1, height: r.height - 12, color: t.border.opacity(dim))
                }
                canvas.fillText(titles[i], x: r.x + r.width / 2, y: r.y + r.height / 2, size: t.fontSize,
                                color: (on ? t.onAccent : t.text).opacity(dim),
                                font: t.font, align: .center, baseline: .middle)
            }
        case .radio:
            for i in titles.indices {
                let r = optionRect(i)
                let cx = r.x + radioSize / 2, cy = r.y + r.height / 2
                let on = i == chosen
                let hot = hoverIndex == i || pressIndex == i
                canvas.fillCircle(x: cx, y: cy, radius: radioSize / 2, color: on ? t.accent.opacity(dim) : t.surface)
                if on {
                    canvas.fillCircle(x: cx, y: cy, radius: 4, color: t.onAccent.opacity(dim))
                } else {
                    canvas.strokeCircle(x: cx, y: cy, radius: radioSize / 2 - 0.75,
                                        color: (hot ? t.accent : t.border).opacity(dim), lineWidth: 1.5)
                }
                canvas.fillText(titles[i], x: r.x + radioSize + radioGap, y: cy, size: t.fontSize,
                                color: t.text.opacity(dim), font: t.font, baseline: .middle)
            }
        }
    }

    override open func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerEnter(let p), .pointerMove(let p):
            let over = option(atX: p.x, y: p.y)
            if over != hoverIndex { hoverIndex = over; setNeedsDisplay() }
        case .pointerExit:
            if hoverIndex != nil { hoverIndex = nil; setNeedsDisplay() }
        default:
            break
        }
        return super.handle(event)
    }

    override open func pointerDown(x: Double, y: Double) {
        pressIndex = option(atX: x, y: y)
        setNeedsDisplay()
    }

    override open func pointerUp(x: Double, y: Double, inside: Bool) {
        // A click: released over the option it started on.
        if inside, let i = pressIndex, option(atX: x, y: y) == i { choose(i) }
        pressIndex = nil
        setNeedsDisplay()
    }

    private func choose(_ i: Int) {
        guard titles.indices.contains(i), i != selection.get() else { return }
        selection.set(i)
        setNeedsDisplay()
    }

    override open func keyDown(_ key: Key) -> Bool {
        guard !titles.isEmpty else { return false }
        let current = selection.get()
        let has = titles.indices.contains(current)
        switch key {
        case .arrowLeft, .arrowUp: choose(has ? max(0, current - 1) : titles.count - 1)
        case .arrowRight, .arrowDown: choose(has ? min(titles.count - 1, current + 1) : 0)
        case .home: choose(0)
        case .end: choose(titles.count - 1)
        default: return false
        }
        return true
    }
}

// MARK: - TextField

/// One line of editable text bound to a String.
///
/// The click (or Tab) that focuses the field selects all its text; after that a click places
/// the caret and a double-click selects everything. Dragging selects a range, also as part of
/// the first click. Arrows, Home and End move the caret; with Shift, they (and clicks) extend
/// the selection. Typing, Backspace and Delete replace or remove the selection. Cut, copy and
/// paste use the system clipboard; line breaks and tabs in pasted text become spaces. Enter
/// calls `onSubmit`.
@MainActor
open class TextField: Node {
    public let text: Binding<String>
    public var placeholder: String { didSet { setNeedsDisplay() } }
    public var onSubmit: (@MainActor () -> Void)?
    /// Caret position, in characters.
    public private(set) var caret = 0
    /// The end of the selection that stays put while the caret moves; equal to `caret` when
    /// nothing is selected.
    private var anchor = 0
    /// The selected characters (empty: just the caret).
    public var selection: Range<Int> { min(anchor, caret)..<max(anchor, caret) }
    /// The current press, while it may select by dragging.
    private var press: (x: Double, isDragging: Bool, selectsAllOnRelease: Bool)?
    private var scrollX = 0.0
    private var caretVisible = true
    private var blink: Task<Void, Never>?

    public init(text: Binding<String>, placeholder: String = "", onSubmit: (@MainActor () -> Void)? = nil) {
        self.text = text; self.placeholder = placeholder; self.onSubmit = onSubmit
        super.init()
        padding = EdgeInsets(horizontal: 10, vertical: 7)
        cornerRadius = 6
        minWidth = 60
    }

    isolated deinit { blink?.cancel() }

    override open var isInteractive: Bool { true }
    override open var acceptsFocus: Bool { true }
    override open var showsFocusRing: Bool { false }  // the border shows focus
    override open var textInputFrame: Rect? { frame }

    override open func measureContent(_ available: Size) -> Size {
        Size(width: available.width.isFinite ? min(available.width, 200) : 200,
             height: theme.font.metrics(size: theme.fontSize).lineHeight)
    }

    private func width(of characters: ArraySlice<Character>) -> Double {
        theme.font.width(of: String(characters), size: theme.fontSize)
    }

    /// Keeps the caret inside the visible part of the text.
    private func scrollToCaret(_ characters: [Character]) {
        let visible = frame.inset(by: padding).width
        let x = width(of: characters[..<caret])
        if x - scrollX > visible - 2 { scrollX = x - visible + 2 }
        if x < scrollX { scrollX = x }
        scrollX = max(0, min(scrollX, max(0, width(of: characters[...]) - visible + 2)))
    }

    override open func draw(in canvas: Canvas) {
        let t = theme
        let characters = Array(text.get())
        clampSelection(to: characters.count)
        scrollToCaret(characters)
        let bounds = frame.inset(by: padding)
        canvas.fillRoundedRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height, radius: cornerRadius, color: t.surface)
        let borderWidth = isFocused ? 2.0 : 1.0
        canvas.strokeRoundedRect(x: frame.x + borderWidth / 2, y: frame.y + borderWidth / 2,
                                 width: frame.width - borderWidth, height: frame.height - borderWidth,
                                 radius: cornerRadius, color: isFocused ? t.accent : isHovered ? t.mutedText : t.border,
                                 lineWidth: borderWidth)
        let midY = bounds.y + bounds.height / 2
        canvas.withState {
            canvas.clip(x: bounds.x - 1, y: frame.y, width: bounds.width + 2, height: frame.height)
            let selection = selection
            if isFocused && !selection.isEmpty {
                let x0 = width(of: characters[..<selection.lowerBound])
                let x1 = width(of: characters[..<selection.upperBound])
                let h = t.font.metrics(size: t.fontSize).lineHeight
                canvas.fillRect(x: bounds.x + x0 - scrollX, y: midY - h / 2, width: x1 - x0, height: h,
                                color: t.accent.opacity(0.3))
            }
            if characters.isEmpty {
                canvas.fillText(placeholder, x: bounds.x, y: midY, size: t.fontSize, color: t.mutedText, font: t.font, baseline: .middle)
            } else {
                canvas.fillText(String(characters), x: bounds.x - scrollX, y: midY, size: t.fontSize,
                                color: isEffectivelyEnabled ? t.text : t.mutedText, font: t.font, baseline: .middle)
            }
            if isFocused && caretVisible && selection.isEmpty {
                let x = bounds.x + width(of: characters[..<caret]) - scrollX
                let h = t.font.metrics(size: t.fontSize).lineHeight * 0.8
                canvas.fillRect(x: (x - 0.75).rounded(), y: midY - h / 2, width: 1.5, height: h, color: t.accent)
            }
        }
    }

    // MARK: Editing

    /// The text may have been changed (shortened) by the app.
    private func clampSelection(to count: Int) {
        caret = min(caret, count)
        anchor = min(anchor, count)
    }

    /// Selects all the text, with the caret at its end.
    public func selectAll() {
        caret = text.get().count
        anchor = 0
        showCaret()
    }

    /// Moves the caret; `extending` keeps the other end of the selection where it is.
    private func moveCaret(to index: Int, extending: Bool) {
        caret = index
        if !extending { anchor = index }
        showCaret()
    }

    /// Replaces the characters in `range` (nil: the selection), leaving the caret after `new`.
    private func replace(_ range: Range<Int>? = nil, with new: String = "") {
        var characters = Array(text.get())
        clampSelection(to: characters.count)
        let range = (range ?? selection).clamped(to: 0..<characters.count)
        characters.replaceSubrange(range, with: new)
        caret = range.lowerBound + new.count
        anchor = caret
        let newText = String(characters)
        if newText != text.get() { text.set(newText) }
        showCaret()
    }

    override open func textInput(_ input: String) -> Bool {
        let typed = input.filter { !$0.isNewline && $0 != "\t" && !($0.asciiValue.map { $0 < 32 || $0 == 127 } ?? false) }
        guard !typed.isEmpty else { return true }
        replace(with: typed)
        return true
    }

    override open func edit(_ command: EditCommand) -> Bool {
        switch command {
        case .copy, .cut:
            let characters = Array(text.get())
            clampSelection(to: characters.count)
            guard !selection.isEmpty else { return true }  // leave the clipboard as it is
            Clipboard.write(String(characters[selection]))
            if command == .cut { replace() }
            return true
        case .paste(let pasted):
            // One line: join the parts with spaces, so words don't run together.
            return textInput(pasted.split { $0.isNewline || $0 == "\t" }.joined(separator: " "))
        }
    }

    override open func keyDown(_ key: Key) -> Bool {
        let count = text.get().count
        clampSelection(to: count)
        let selection = selection, shift = root?.isShiftDown == true
        switch key {
        case .backspace: replace(selection.isEmpty ? max(0, caret - 1)..<caret : selection)
        case .delete: replace(selection.isEmpty ? caret..<min(count, caret + 1) : selection)
        // Without Shift, an arrow first collapses the selection to its end on that side.
        case .arrowLeft:
            moveCaret(to: shift || selection.isEmpty ? max(0, caret - 1) : selection.lowerBound, extending: shift)
        case .arrowRight:
            moveCaret(to: shift || selection.isEmpty ? min(count, caret + 1) : selection.upperBound, extending: shift)
        case .home: moveCaret(to: 0, extending: shift)
        case .end: moveCaret(to: count, extending: shift)
        case .enter: onSubmit?()
        default: return false
        }
        return true
    }

    override open func pointerDown(x: Double, y: Double) {
        clampSelection(to: text.get().count)
        let isFirst = root?.pressMovedFocus == true
        let extending = !isFirst && root?.isShiftDown == true
        if !extending, let root, root.clickCount > 1 {
            press = nil  // moving during a double-click leaves everything selected
            selectAll()
            return
        }
        press = (x, isDragging: false, selectsAllOnRelease: isFirst)
        moveCaret(to: characterIndex(at: x), extending: extending)
    }

    override open func pointerDragged(x: Double, y: Double) {
        guard let start = press, start.isDragging || abs(x - start.x) >= 3 else { return }  // ignore a shaky click
        press?.isDragging = true
        moveCaret(to: characterIndex(at: x), extending: true)
    }

    override open func pointerUp(x: Double, y: Double, inside: Bool) {
        if let press, press.selectsAllOnRelease, !press.isDragging { selectAll() }
        press = nil
    }

    /// The character boundary nearest `x` (in the field's own coordinates).
    private func characterIndex(at x: Double) -> Int {
        let characters = Array(text.get())
        let target = x - padding.left + scrollX
        var best = 0, bestDistance = Double.infinity
        for i in 0...characters.count {
            let d = abs(width(of: characters[..<i]) - target)
            if d < bestDistance { best = i; bestDistance = d } else { break }
        }
        return best
    }

    // MARK: Caret blink

    override func willTakeFocus() {
        press = nil
        caret = text.get().count
        anchor = root?.focusVisible == true ? 0 : caret  // Tab selects everything
    }

    override open func focusChanged() {
        blink?.cancel()
        blink = nil
        if isFocused { showCaret() }
    }

    /// Shows the caret now and restarts the blink cycle (only while focused).
    private func showCaret() {
        caretVisible = true
        setNeedsDisplay()
        blink?.cancel()
        guard isFocused else { return }
        blink = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(530))
                guard let self, !Task.isCancelled else { return }
                self.caretVisible.toggle()
                self.setNeedsDisplay()
            }
        }
    }
}

// MARK: - CanvasView

/// Custom drawing with a `Canvas`, clipped to the node's frame. `draw` gets the canvas and
/// the frame (in points). `@Observable` state it reads redraws the app when it changes.
@MainActor
open class CanvasView: Node {
    private let drawer: @MainActor (Canvas, Rect) -> Void

    public init(width: Double? = nil, height: Double? = nil, draw: @escaping @MainActor (Canvas, Rect) -> Void) {
        drawer = draw
        super.init()
        self.width = width
        self.height = height
    }

    override open func draw(in canvas: Canvas) {
        canvas.withState {
            canvas.clip(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            drawer(canvas, frame)
        }
    }
}
