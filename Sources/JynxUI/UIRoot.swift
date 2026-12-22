import Jynx2D
import JynxCore
import Observation

/// Owns a node tree: lays it out, draws it into a `Canvas`, and routes input to it.
///
/// Layout runs only when needed: after `setNeedsLayout()`, a size change, or a change to
/// `@Observable` state read during the previous layout (closures like `Label { ... }`,
/// `hidden(when:)`, `ForEach` items). Hover, press and focus changes only redraw.
@MainActor
public final class UIRoot {
    public let content: Node
    public var theme: Theme { didSet { setNeedsLayout() } }
    /// Size in points, from the last `layout`.
    public private(set) var size = Size.zero
    /// The smallest scale the UI may shrink to so that its content fits `size` (1, the
    /// default, never shrinks). With 0.8: content that fits at 0.85 is drawn at 0.85; content
    /// that would need 0.7 is drawn at 0.8 and clipped. The content is laid out in
    /// `size / fitScale` points.
    public var autoScale = 1.0 { didSet { if autoScale != oldValue { setNeedsLayout() } } }
    /// The scale chosen by the last `layout` (see `autoScale`): 1 when the content fits.
    public private(set) var fitScale = 1.0
    /// Called when the UI wants a frame drawn (connect it to `FrameScheduler.requestFrame`).
    public var onNeedsFrame: (@MainActor () -> Void)?
    /// Closes the modal layer this UI is shown in, with a result: what `DismissButton` and an
    /// unused Escape (as `.cancel`) call. Returns false if the UI isn't shown as a modal.
    /// `UILayer` connects it to `AppContext.dismissModalLayer`.
    public var dismissModal: (@MainActor (ModalResult) -> Bool)?
    public private(set) var needsLayout = true
    /// How many layouts have run (for tests and debugging).
    public private(set) var layoutCount = 0

    public private(set) weak var focused: Node?
    public private(set) weak var hovered: Node?
    /// The node a pointer press went to: it gets the pointer until the last button is released.
    public private(set) weak var pressed: Node?
    /// Focus came from the keyboard, so draw a focus ring.
    public private(set) var focusVisible = false
    /// Whether the UI has keyboard focus (in the window, and among the window's layers).
    /// While inactive, the focused node keeps its place but `isFocused` is false.
    public private(set) var isActive = true
    /// Pixels per point, from the last `handle` or `draw`, including `fitScale`.
    public private(set) var scale = 1.0
    /// Whether a Shift key is held, for controls that extend a selection with it.
    public private(set) var isShiftDown = false
    /// How many primary presses in a row the latest one makes: 2 for a double-click. Presses
    /// count together when they are on the same node, close together and within
    /// `multiClickInterval`. Set before the node's `pointerDown`.
    public private(set) var clickCount = 0
    /// Whether the latest press gave the pressed node keyboard focus (it didn't have it before).
    public private(set) var pressMovedFocus = false
    /// The longest time between the presses of a double-click.
    public var multiClickInterval = Duration.milliseconds(500)
    private var lastClick: (time: ContinuousClock.Instant, x: Double, y: Double)?
    private weak var lastClicked: Node?
    private var lastPointer: (x: Double, y: Double)?
    private var pressedButtons: Set<PointerButton> = []
    /// Who took each held key's keyDown, so its keyUp goes there too.
    private var keyTargets: [Key: Node] = [:]
    private var isLayingOut = false

    public init(theme: Theme = .light, content: Node) {
        self.theme = theme
        self.content = content
        content.root = self
    }

    // MARK: Invalidation

    public func setNeedsLayout() {
        guard !isLayingOut else { return }  // children replaced during layout are laid out in it
        needsLayout = true
        onNeedsFrame?()
    }

    public func setNeedsDisplay() {
        onNeedsFrame?()
    }

    // MARK: Layout and drawing

    /// Lays out the tree to fill `width` x `height` points, if anything changed.
    public func layout(width: Double, height: Double) {
        let newSize = Size(width: width, height: height)
        if newSize != size {
            size = newSize
            needsLayout = true
        }
        guard needsLayout else { return }
        needsLayout = false
        layoutCount += 1
        isLayingOut = true
        withObservationTracking {
            content.prepareTree()
            fitScale = chooseFitScale()
            content.place(Rect(x: 0, y: 0, width: size.width / fitScale, height: size.height / fitScale))
        } onChange: { [weak self] in
            Task { @MainActor in self?.setNeedsLayout() }
        }
        isLayingOut = false
        if let p = lastPointer, pressed == nil { updateHover(x: p.x, y: p.y) }  // things may have moved
    }

    /// The largest scale in `autoScale...1` at which the content fits `size`, or `autoScale`
    /// if it doesn't fit even then. A `SizeSelector` in the tree tries its own options first:
    /// the UI shrinks only if none fits at full size.
    private func chooseFitScale() -> Double {
        let minScale = min(1, max(0.01, autoScale))
        guard minScale < 1, size.width > 0, size.height > 0 else { return 1 }
        func fits(_ s: Double) -> Bool {
            let available = Size(width: size.width / s, height: size.height / s)
            return SizeSelector.fits(content.measure(available), in: available)
        }
        if fits(1) { return 1 }
        if !fits(minScale) { return minScale }
        // Fits at `low`, not at `high`. Wrapping text makes the fit depend on the width,
        // so search rather than compute it from one measurement.
        var low = minScale, high = 1.0
        while high - low > 0.002 {
            let mid = (low + high) / 2
            if fits(mid) { low = mid } else { high = mid }
        }
        return low
    }

    /// Records the tree's drawing, scaled from points to pixels by `scale` (and `fitScale`).
    public func draw(_ canvas: Canvas, scale: Double) {
        self.scale = scale * fitScale
        canvas.withState {
            canvas.scale(self.scale)
            content.render(canvas)
        }
    }

    // MARK: Input

    /// Routes an event into the tree. Positions are in pixels from the UI's top-left corner;
    /// each node gets them in its own coordinates, in points (shrunk by `fitScale`). Returns
    /// true if the UI used it.
    ///
    /// - Pointer: moves, presses and releases go to the interactive node under the pointer,
    ///   which also gets `pointerEnter` / `pointerExit` as the pointer comes and goes. A press
    ///   captures the pointer for that node until the last button is released.
    /// - Scrolling goes to the node under the pointer, then its ancestors, until one scrolls.
    /// - Keys and text go to the focused node, then its ancestors. A key's release goes to
    ///   whoever took its press. Unused Tab moves focus; unused Escape closes the modal the UI
    ///   is shown in (as `.cancel`), or else clears the focus.
    @discardableResult
    public func handle(_ event: InputEvent, scale: Double) -> Bool {
        self.scale = scale * fitScale
        let event = event.converted(originX: 0, originY: 0, scale: 1 / self.scale)
        switch event {
        case .pointerEnter(let p), .pointerMove(let p):
            lastPointer = (p.x, p.y)
            updateHover(x: p.x, y: p.y)
            if let target = pressed ?? hovered { _ = deliver(.pointerMove(p), to: target) }
            return pressed != nil || hovered != nil

        case .pointerDown(let p):
            lastPointer = (p.x, p.y)
            let target: Node
            if let pressed {
                target = pressed  // another button while one is held
            } else {
                updateHover(x: p.x, y: p.y)  // e.g. a touch, with no move before it
                let hit = content.hitTest(x: p.x, y: p.y, interactiveOnly: true)
                let oldFocus = focused
                focus(hit?.acceptsFocus == true ? hit : nil)
                pressMovedFocus = focused != nil && focused !== oldFocus
                guard let hit else { return false }
                target = hit
                pressed = hit
            }
            pressedButtons.insert(p.button)
            if p.button == .primary {
                countClick(on: target, x: p.x, y: p.y)
                target.isPressed = true
            }
            _ = deliver(event, to: target)
            return true

        case .pointerUp(let p):
            guard let target = pressed, pressedButtons.contains(p.button) else { return false }
            updateHover(x: p.x, y: p.y)  // while still pressed: `isHovered` says whether it ended over the node
            pressedButtons.remove(p.button)
            if p.button == .primary { target.isPressed = false }
            _ = deliver(event, to: target)
            if pressedButtons.isEmpty {
                pressed = nil
                updateHover(x: p.x, y: p.y)
            }
            return true

        case .pointerExit:
            lastPointer = nil
            if pressed == nil { setHovered(nil, x: 0, y: 0) }
            return false

        case .scroll(let s):
            var node = content.hitTest(x: s.x, y: s.y, interactiveOnly: false)
            while let n = node {
                if n.isEffectivelyEnabled, deliver(event, to: n) { return true }
                node = n.parent
            }
            return false

        case .keyDown(let key):
            if key == .shiftLeft || key == .shiftRight { isShiftDown = true }
            if let taker = deliverToFocus(event) { keyTargets[key] = taker; return true }
            if key == .tab { return moveFocus(backward: isShiftDown) }
            if key == .escape, dismissModal?(.cancel) == true { return true }
            if key == .escape, focused != nil { focus(nil); return true }
            return false

        case .keyUp(let key):
            if key == .shiftLeft || key == .shiftRight { isShiftDown = false }
            if let taker = keyTargets.removeValue(forKey: key) { return deliver(event, to: taker) }
            return deliverToFocus(event) != nil

        case .text, .edit:
            return deliverToFocus(event) != nil

        case .focusGained:
            setActive(true)
            return true

        case .focusLost:
            setActive(false)
            isShiftDown = false
            keyTargets = [:]
            return true
        }
    }

    private func countClick(on node: Node, x: Double, y: Double) {
        let now = ContinuousClock.now
        if let last = lastClick, lastClicked === node, now - last.time <= multiClickInterval,
           abs(x - last.x) <= 8, abs(y - last.y) <= 8 {  // a finger's second tap lands a little way off
            clickCount += 1
        } else {
            clickCount = 1
        }
        lastClick = (now, x, y)
        lastClicked = node
    }

    /// Whether the UI stops the pointer at a point (in pixels): something there is
    /// interactive or has a background or border. Elsewhere it is see-through.
    public func blocksPointer(x: Double, y: Double) -> Bool {
        content.blocksPointer(x: x / scale, y: y / scale)
    }

    /// Calls `body` for every node that isn't hidden (nor inside a hidden node), parents first.
    public func forEachVisibleNode(_ body: (Node) -> Void) {
        func visit(_ node: Node) {
            guard !node.isHidden else { return }
            body(node)
            node.children.forEach(visit)
        }
        visit(content)
    }

    /// `event` (root coordinates, points) in `node`'s coordinates.
    private func deliver(_ event: InputEvent, to node: Node) -> Bool {
        node.handle(event.converted(originX: node.frame.x, originY: node.frame.y))
    }

    /// Where the focused node takes text, in the root's points (its `textInputFrame` times
    /// `fitScale`), while the UI is active; otherwise nil.
    public var textInputFrame: Rect? {
        guard isActive, let focused, focused.isEffectivelyEnabled, let f = focused.textInputFrame else { return nil }
        return Rect(x: f.x * fitScale, y: f.y * fitScale, width: f.width * fitScale, height: f.height * fitScale)
    }

    /// Offers a key or text event to the focused node, then its ancestors. Returns the taker.
    private func deliverToFocus(_ event: InputEvent) -> Node? {
        guard isActive, let focused, focused.isEffectivelyEnabled else { return nil }
        var node: Node? = focused
        while let n = node {
            if deliver(event, to: n) { return n }
            node = n.parent
        }
        return nil
    }

    private func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        focused?.isFocused = active
    }

    /// Gives `node` keyboard focus (nil: nobody). `visible` draws a focus ring.
    public func focus(_ node: Node?, visible: Bool = false) {
        focusVisible = visible
        setNeedsDisplay()
        guard node !== focused else { return }
        let old = focused
        focused = node
        old?.isFocused = false
        node?.willTakeFocus()
        node?.isFocused = isActive
    }

    /// Visible, enabled nodes that accept focus, in tree order.
    public func focusableNodes() -> [Node] {
        var result: [Node] = []
        func visit(_ node: Node) {
            guard !node.isHidden, node.isEnabled else { return }
            if node.acceptsFocus { result.append(node) }
            node.children.forEach(visit)
        }
        visit(content)
        return result
    }

    /// Moves focus to the next (or previous) focusable node. Past either end, clears focus and
    /// returns false: the Tab is unused, so a UI containing this one (around an `AppView`)
    /// moves on to its next control; at the top level, the next Tab starts over.
    private func moveFocus(backward: Bool) -> Bool {
        let nodes = focusableNodes()
        guard !nodes.isEmpty else { return false }
        let next: Int
        if let index = focused.flatMap({ f in nodes.firstIndex { $0 === f } }) {
            next = index + (backward ? -1 : 1)
            guard nodes.indices.contains(next) else {
                focus(nil)
                return false
            }
        } else {
            next = backward ? nodes.count - 1 : 0
        }
        focus(nodes[next], visible: true)
        // Keyboard focus may land on something scrolled out of sight.
        var ancestor = nodes[next].parent
        while let a = ancestor {
            (a as? ScrollView)?.scrollIntoView(nodes[next])
            ancestor = a.parent
        }
        return true
    }

    /// While a node is pressed, only it can be hovered (when the pointer is over it).
    private func updateHover(x: Double, y: Double) {
        let over = content.hitTest(x: x, y: y, interactiveOnly: true)
        if let pressed {
            setHovered(over.map { $0.isDescendant(of: pressed) } == true ? pressed : nil, x: x, y: y)
        } else {
            setHovered(over, x: x, y: y)
        }
    }

    /// Moves the hover to `node`, telling the old and new nodes (pointer at x, y).
    private func setHovered(_ node: Node?, x: Double, y: Double) {
        guard node !== hovered else { return }
        if let old = hovered {
            old.isHovered = false
            _ = old.handle(.pointerExit)
        }
        hovered = node
        if let node {
            node.isHovered = true
            _ = deliver(.pointerEnter(PointerEvent(x: x, y: y, button: .none)), to: node)
        }
    }

    /// Called before `node` leaves the tree: it can no longer be focused, hovered or pressed.
    func willRemove(_ node: Node) {
        if let f = focused, f.isDescendant(of: node) { f.isFocused = false; focused = nil }
        if let h = hovered, h.isDescendant(of: node) { h.isHovered = false; hovered = nil }
        if let p = pressed, p.isDescendant(of: node) { p.isPressed = false; pressed = nil; pressedButtons = [] }
        keyTargets = keyTargets.filter { !$0.value.isDescendant(of: node) }
    }
}
