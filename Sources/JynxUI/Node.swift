import Jynx2D
import JynxCore

/// Builds child lists: `VStack { Label("A"); if wide { Label("B") } }`.
///
/// The builder runs once, when the node is created. `if` and `for` inside it are not
/// re-evaluated later: for content that changes, use `ForEach`, `Dynamic`, `hidden(when:)`,
/// or closures like `Label { model.title }`.
@resultBuilder
public enum NodeBuilder {
    public static func buildExpression(_ node: Node) -> [Node] { [node] }
    public static func buildExpression(_ nodes: [Node]) -> [Node] { nodes }
    public static func buildBlock(_ parts: [Node]...) -> [Node] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [Node]?) -> [Node] { part ?? [] }
    public static func buildEither(first: [Node]) -> [Node] { first }
    public static func buildEither(second: [Node]) -> [Node] { second }
    public static func buildArray(_ parts: [[Node]]) -> [Node] { parts.flatMap { $0 } }
}

/// One element of the UI tree: a rectangle with optional background and border, children,
/// and layout properties. Subclasses draw content and handle input.
///
/// Sizes and positions are in points (`UIRoot` scales them to pixels). `frame` is in the
/// root's coordinates. Configure nodes with the chainable modifiers:
/// `Label("Hi").padding(8).background(.white, cornerRadius: 6)`.
///
/// The base class lays its children over each other, each filling the padded frame.
@MainActor
open class Node {
    /// Position and size from the last layout, in points from the root's top-left corner.
    public internal(set) var frame = Rect.zero
    public private(set) var children: [Node] = []
    public private(set) weak var parent: Node?
    /// The root this node is attached to, if any.
    public internal(set) weak var root: UIRoot? {
        didSet { if root !== oldValue { for child in children { child.root = root } } }
    }

    // MARK: Layout properties

    public var padding = EdgeInsets.zero
    /// Fixed size; nil means "from the content".
    public var width: Double?
    public var height: Double?
    public var minWidth = 0.0, minHeight = 0.0
    public var maxWidth = Double.infinity, maxHeight = Double.infinity
    /// In a stack: share of leftover space along the stack's axis (0: none).
    public var flex = 0.0
    /// In a stack: overrides the stack's `alignment` for this node.
    public var alignSelf: Alignment?
    /// In a `Grid`: how many columns this node's cell takes.
    public var gridColumnSpan = 1

    // MARK: Appearance

    public var background: Color?
    /// A theme colour for the background, used instead of `background` (follows theme changes).
    public var themeBackground: KeyPath<Theme, Color>?
    public var cornerRadius = 0.0
    public var borderColor: Color?
    /// A theme colour for the border, used instead of `borderColor`.
    public var themeBorder: KeyPath<Theme, Color>?
    public var borderWidth = 1.0

    // MARK: State

    var hiddenWhen: (@MainActor () -> Bool)?
    var disabledWhen: (@MainActor () -> Bool)?
    /// Hidden nodes take no space and get no input.
    public internal(set) var isHidden = false
    /// From `disabled(when:)`. See also `isEffectivelyEnabled`.
    public internal(set) var isEnabled = true
    /// Enabled, and every ancestor enabled too.
    public var isEffectivelyEnabled: Bool { isEnabled && (parent?.isEffectivelyEnabled ?? true) }

    public internal(set) var isHovered = false {
        didSet { if isHovered != oldValue { setNeedsDisplay() } }
    }
    public internal(set) var isPressed = false {
        didSet { if isPressed != oldValue { setNeedsDisplay() } }
    }
    public internal(set) var isFocused = false {
        didSet { if isFocused != oldValue { setNeedsDisplay(); focusChanged() } }
    }

    public init() {}

    public init(@NodeBuilder _ content: () -> [Node]) {
        setChildren(content())
    }

    /// The root's theme (or `.light` while detached).
    public var theme: Theme { root?.theme ?? .light }

    // MARK: Children

    /// Replaces the children. Nodes that stay keep their state.
    public func setChildren(_ nodes: [Node]) {
        for old in children where !nodes.contains(where: { $0 === old }) {
            root?.willRemove(old)
            old.parent = nil
            old.root = nil
        }
        children = nodes
        for node in nodes {
            node.parent = self
            node.root = root
        }
        setNeedsLayout()
    }

    public func isDescendant(of ancestor: Node) -> Bool {
        var node: Node? = self
        while let n = node {
            if n === ancestor { return true }
            node = n.parent
        }
        return false
    }

    // MARK: Invalidation

    /// Layout and drawing will be redone before the next frame.
    public func setNeedsLayout() { root?.setNeedsLayout() }
    /// Drawing (not layout) will be redone: for changes in appearance only.
    public func setNeedsDisplay() { root?.setNeedsDisplay() }

    // MARK: Layout

    /// Called on every node before each layout, parents first: read bound values here.
    /// Reads of `@Observable` state are tracked, and changes cause a new layout.
    open func prepare() {}

    func prepareTree() {
        isHidden = hiddenWhen?() ?? false
        isEnabled = !(disabledWhen?() ?? false)
        prepare()
        if !isHidden { for child in children { child.prepareTree() } }
    }

    /// The size this node wants, given at most `available` (either may be infinite).
    public final func measure(_ available: Size) -> Size {
        if isHidden { return .zero }
        let outerWidth = width ?? min(available.width, maxWidth)
        let outerHeight = height ?? min(available.height, maxHeight)
        let content = width != nil && height != nil ? .zero : measureContent(Size(
            width: max(0, outerWidth - padding.horizontal), height: max(0, outerHeight - padding.vertical)))
        let w = width ?? content.width + padding.horizontal
        let h = height ?? content.height + padding.vertical
        return Size(width: min(max(w, minWidth), maxWidth), height: min(max(h, minHeight), maxHeight))
    }

    /// Size of the content (inside the padding), given at most `available`.
    open func measureContent(_ available: Size) -> Size {
        var size = Size.zero
        for child in children where !child.isHidden {
            let s = child.measure(available)
            size = Size(width: max(size.width, s.width), height: max(size.height, s.height))
        }
        return size
    }

    /// Sets the frame and lays out the children inside the padding.
    public final func place(_ rect: Rect) {
        frame = rect
        layoutChildren(in: rect.inset(by: padding))
    }

    /// Positions the children within `bounds` (the frame minus padding). The default fills
    /// `bounds` with each child, except children with a fixed size, which are centred.
    open func layoutChildren(in bounds: Rect) {
        for child in children where !child.isHidden {
            let s = child.measure(Size(width: bounds.width, height: bounds.height))
            let w = child.width != nil || child.maxWidth < bounds.width ? min(s.width, bounds.width) : bounds.width
            let h = child.height != nil || child.maxHeight < bounds.height ? min(s.height, bounds.height) : bounds.height
            child.place(Rect(x: bounds.x + (bounds.width - w) / 2, y: bounds.y + (bounds.height - h) / 2, width: w, height: h))
        }
    }

    // MARK: Drawing

    final func render(_ canvas: Canvas) {
        guard !isHidden else { return }
        if let background = themeBackground.map({ theme[keyPath: $0] }) ?? background {
            canvas.fillRoundedRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height, radius: cornerRadius, color: background)
        }
        if let borderColor = themeBorder.map({ theme[keyPath: $0] }) ?? borderColor, borderWidth > 0 {
            let r = frame.insetBy(borderWidth / 2)
            canvas.strokeRoundedRect(x: r.x, y: r.y, width: r.width, height: r.height,
                                     radius: max(0, cornerRadius - borderWidth / 2), color: borderColor, lineWidth: borderWidth)
        }
        draw(in: canvas)
        drawChildren(canvas)
        if isFocused, showsFocusRing, root?.focusVisible == true {
            let r = frame.insetBy(-2.5)
            canvas.strokeRoundedRect(x: r.x, y: r.y, width: r.width, height: r.height, radius: cornerRadius + 2.5,
                                     color: theme.focusRing, lineWidth: 2)
        }
    }

    /// Draws this node's own content, between its background and its children.
    open func draw(in canvas: Canvas) {}

    open func drawChildren(_ canvas: Canvas) {
        for child in children { child.render(canvas) }
    }

    /// Whether keyboard focus draws a ring around the frame.
    open var showsFocusRing: Bool { true }

    // MARK: Input
    //
    // `UIRoot` sends each node the events meant for it through `handle(_:)`, with positions in
    // the node's own coordinates: points from its frame's top-left corner. The default
    // `handle` calls the simpler methods below; override it to see every event (enter and
    // exit, other mouse buttons, key releases, focus).

    /// Gets pointer presses (and hover/press state). Non-interactive nodes are transparent to clicks.
    open var isInteractive: Bool { false }
    /// Can take keyboard focus (by click, or by Tab).
    open var acceptsFocus: Bool { false }

    /// An event for this node, in its own coordinates. Pointer events come while it is
    /// hovered or pressed (a press captures the pointer until the last button is released);
    /// key, text and focus events while it or a descendant is focused; scrolling when it is
    /// under the pointer. Return true if used: unused keys, text and scrolling go on to the parent.
    open func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary:
            pointerDown(x: p.x, y: p.y); return true
        case .pointerMove(let p) where isPressed:
            pointerDragged(x: p.x, y: p.y); return true
        case .pointerUp(let p) where p.button == .primary:
            pointerUp(x: p.x, y: p.y, inside: isHovered); return true
        case .scroll(let s):
            return scroll(dx: s.dx, dy: s.dy)
        case .keyDown(let key):
            return keyDown(key)
        case .text(let text):
            return textInput(text)
        case .edit(let command):
            return edit(command)
        default:
            return false
        }
    }

    /// The primary button went down over this node.
    open func pointerDown(x: Double, y: Double) {}
    /// The pointer moved while this node was pressed (it may be outside the frame).
    open func pointerDragged(x: Double, y: Double) {}
    /// The press ended; `inside` tells whether it ended over this node (a click).
    open func pointerUp(x: Double, y: Double, inside: Bool) {}
    /// Return true if the node scrolled (otherwise the parent gets a try).
    open func scroll(dx: Double, dy: Double) -> Bool { false }
    /// Keys while focused. Return true if handled.
    open func keyDown(_ key: Key) -> Bool { false }
    /// Typed text while focused. Return true if handled.
    open func textInput(_ text: String) -> Bool { false }
    /// Cut, copy or paste while focused. Return true if handled.
    open func edit(_ command: EditCommand) -> Bool { false }
    /// Where text is typed into the node while it is focused, in points like `frame` (the
    /// whole frame, for a text field), or nil if it doesn't take text. While the focused node
    /// has one, a phone or tablet shows its on-screen keyboard (see `UIRoot.textInputFrame`).
    open var textInputFrame: Rect? { nil }
    /// Focus is moving here from elsewhere in the UI (`root.focusVisible`: by keyboard). Unlike
    /// `focusChanged`, not called when the window or layer regains focus with this node focused.
    func willTakeFocus() {}
    /// `isFocused` changed.
    open func focusChanged() {}

    /// Whether this node stops the pointer at a point (root coordinates): it, or a visible
    /// descendant there, is enabled and interactive, has a background or border, or draws
    /// a shape or image.
    func blocksPointer(x: Double, y: Double) -> Bool {
        guard !isHidden, frame.contains(x: x, y: y) else { return false }
        if children.contains(where: { $0.blocksPointer(x: x, y: y) }) { return true }
        return (isInteractive && isEffectivelyEnabled) || background != nil || themeBackground != nil
            || borderColor != nil || themeBorder != nil || drawsOpaqueContent
    }

    /// Whether `draw(in:)` covers the frame, so it stops the pointer like a background does.
    var drawsOpaqueContent: Bool { false }

    /// The deepest visible node at a point; with `interactiveOnly`, the deepest enabled interactive one.
    func hitTest(x: Double, y: Double, interactiveOnly: Bool) -> Node? {
        guard !isHidden, frame.contains(x: x, y: y) else { return nil }
        for child in children.reversed() {
            if let hit = child.hitTest(x: x, y: y, interactiveOnly: interactiveOnly) { return hit }
        }
        if !interactiveOnly { return self }
        return isInteractive && isEffectivelyEnabled ? self : nil
    }
}

// MARK: - Modifiers

extension Node {
    @discardableResult public func padding(_ all: Double) -> Self {
        padding = EdgeInsets(all: all); setNeedsLayout(); return self
    }

    @discardableResult public func padding(horizontal: Double = 0, vertical: Double = 0) -> Self {
        padding = EdgeInsets(horizontal: horizontal, vertical: vertical); setNeedsLayout(); return self
    }

    @discardableResult public func padding(_ insets: EdgeInsets) -> Self {
        padding = insets; setNeedsLayout(); return self
    }

    /// Fixed width and/or height in points.
    @discardableResult public func frame(width: Double? = nil, height: Double? = nil) -> Self {
        if let width { self.width = width }
        if let height { self.height = height }
        setNeedsLayout(); return self
    }

    @discardableResult public func frame(minWidth: Double? = nil, maxWidth: Double? = nil,
                                         minHeight: Double? = nil, maxHeight: Double? = nil) -> Self {
        if let minWidth { self.minWidth = minWidth }
        if let maxWidth { self.maxWidth = maxWidth }
        if let minHeight { self.minHeight = minHeight }
        if let maxHeight { self.maxHeight = maxHeight }
        setNeedsLayout(); return self
    }

    /// In a stack: take a share of the leftover space along the stack's axis.
    @discardableResult public func flex(_ grow: Double = 1) -> Self {
        flex = grow; setNeedsLayout(); return self
    }

    @discardableResult public func align(_ alignment: Alignment) -> Self {
        alignSelf = alignment; setNeedsLayout(); return self
    }

    @discardableResult public func background(_ color: Color?, cornerRadius: Double? = nil) -> Self {
        background = color
        if let cornerRadius { self.cornerRadius = cornerRadius }
        setNeedsDisplay(); return self
    }

    /// A background from the theme, e.g. `.background(\.surface)`: it follows theme changes.
    @discardableResult public func background(_ color: KeyPath<Theme, Color>, cornerRadius: Double? = nil) -> Self {
        themeBackground = color
        if let cornerRadius { self.cornerRadius = cornerRadius }
        setNeedsDisplay(); return self
    }

    @discardableResult public func border(_ color: Color?, width: Double = 1) -> Self {
        borderColor = color; borderWidth = width; setNeedsDisplay(); return self
    }

    @discardableResult public func border(_ color: KeyPath<Theme, Color>, width: Double = 1) -> Self {
        themeBorder = color; borderWidth = width; setNeedsDisplay(); return self
    }

    @discardableResult public func cornerRadius(_ radius: Double) -> Self {
        cornerRadius = radius; setNeedsDisplay(); return self
    }

    /// Hides the node (no space, no input) whenever `condition` returns true. Re-evaluated
    /// before each layout; `@Observable` state it reads triggers a new layout when it changes.
    @discardableResult public func hidden(when condition: @escaping @MainActor () -> Bool) -> Self {
        hiddenWhen = condition; setNeedsLayout(); return self
    }

    /// Disables the node and its children (no input or focus) whenever `condition` returns true.
    @discardableResult public func disabled(when condition: @escaping @MainActor () -> Bool) -> Self {
        disabledWhen = condition; setNeedsLayout(); return self
    }
}
