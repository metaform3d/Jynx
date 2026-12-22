import Jynx2D
import JynxCore
@testable import JynxUI
import Observation
import Testing

@Observable @MainActor
final class Model {
    var count = 0
    var name = ""
    var flag = false
    var level = 0.5
    var choice = 1
    var items: [Int] = [1, 2, 3]
}

@MainActor
func press(_ root: UIRoot, _ x: Double, _ y: Double) {
    root.handle(.pointerDown(PointerEvent(x: x, y: y, button: .primary)), scale: 1)
    root.handle(.pointerUp(PointerEvent(x: x, y: y, button: .primary)), scale: 1)
}

@MainActor
func center(_ node: Node) -> (Double, Double) { (node.frame.x + node.frame.width / 2, node.frame.y + node.frame.height / 2) }

@MainActor
@Suite struct LayoutTests {
    @Test func vstackStacksAndStretches() {
        let a = Node().frame(height: 30), b = Node().frame(height: 50)
        let root = UIRoot(content: VStack(spacing: 10, children: [a, b]).padding(5))
        root.layout(width: 200, height: 300)
        #expect(a.frame == Rect(x: 5, y: 5, width: 190, height: 30))
        #expect(b.frame == Rect(x: 5, y: 45, width: 190, height: 50))
    }

    @Test func flexSharesLeftoverSpace() {
        let fixed = Node().frame(width: 40), one = Node().flex(1), two = Node().flex(2)
        let root = UIRoot(content: HStack(spacing: 0, alignment: .stretch, children: [fixed, one, two]))
        root.layout(width: 340, height: 20)
        #expect(fixed.frame.width == 40)
        #expect(one.frame.width == 100 && one.frame.x == 40)
        #expect(two.frame.width == 200 && two.frame.x == 140)
        #expect(two.frame.height == 20)
    }

    @Test func alignmentAndJustify() {
        let a = Node().frame(width: 20, height: 10)
        let root = UIRoot(content: HStack(alignment: .center, justify: .end, children: [a]))
        root.layout(width: 100, height: 50)
        #expect(a.frame == Rect(x: 80, y: 20, width: 20, height: 10))
    }

    @Test func spacerPushesApart() {
        let a = Node().frame(width: 10, height: 10), b = Node().frame(width: 10, height: 10)
        let root = UIRoot(content: HStack(spacing: 0, children: [a, Spacer(), b]))
        root.layout(width: 100, height: 10)
        #expect(a.frame.x == 0 && b.frame.x == 90)
    }

    @Test func hiddenNodesTakeNoSpace() {
        let model = Model()
        let a = Node().frame(height: 10).hidden(when: { !model.flag }), b = Node().frame(height: 10)
        let root = UIRoot(content: VStack(spacing: 5, children: [a, b]))
        root.layout(width: 50, height: 100)
        #expect(b.frame.y == 0)
    }

    @Test func labelsWrapToTheWidth() {
        let label = Label("one two three four five six seven eight nine ten").wrap()
        let root = UIRoot(content: VStack(children: [label]))
        root.layout(width: 80, height: 500)
        let lineHeight = Font.default.metrics(size: 14).lineHeight
        #expect(label.frame.height > lineHeight * 2.5)
        #expect(label.frame.width <= 80)
    }

    @Test func scrollViewClampsAndMovesContent() {
        let rows = (0..<20).map { _ in Node().frame(height: 50) as Node }
        let scroll = ScrollView { VStack(spacing: 0, children: rows) }
        let root = UIRoot(content: scroll)
        root.layout(width: 100, height: 200)
        #expect(root.handle(.scroll(ScrollEvent(x: 50, y: 50, dx: 0, dy: 120)), scale: 1))
        root.layout(width: 100, height: 200)
        #expect(scroll.offset == 120 && rows[0].frame.y == -120)
        root.handle(.scroll(ScrollEvent(x: 50, y: 50, dx: 0, dy: 5000)), scale: 1)
        root.layout(width: 100, height: 200)
        #expect(scroll.offset == 800)  // 20 x 50 - 200
    }

    @Test func tabScrollsFocusIntoView() {
        let buttons = (0..<10).map { i in Button("\(i)") {}.frame(height: 50) as Node }
        let scroll = ScrollView { VStack(spacing: 0, children: buttons) }
        let root = UIRoot(content: scroll)
        root.layout(width: 100, height: 120)
        for _ in 0..<5 { root.handle(.keyDown(.tab), scale: 1) }  // focus button 4: content y 200...250
        root.layout(width: 100, height: 120)
        #expect(root.focused === buttons[4])
        #expect(scroll.offset == 138)  // its bottom (250) plus an 8-point margin at the viewport's bottom
        #expect(buttons[4].frame.maxY <= 120)
    }

    @Test func autoScaleShrinksToFit() {
        let box = Node().frame(width: 200, height: 100)
        let root = UIRoot(content: HStack(children: [box]))
        root.layout(width: 300, height: 100)
        #expect(root.fitScale == 1)  // fits: autoScale is off by default anyway

        root.autoScale = 0.5
        root.layout(width: 170, height: 100)
        #expect(abs(root.fitScale - 0.85) < 0.005)  // largest scale that fits
        #expect(box.frame.width == 200)

        root.layout(width: 80, height: 100)
        #expect(root.fitScale == 0.5)  // would need 0.4: stops at autoScale and clips

        root.layout(width: 400, height: 200)
        #expect(root.fitScale == 1)  // never grows
    }

    @Test func autoScaleConvertsInput() {
        var clicks = 0
        let button = Button("Go") { clicks += 1 }.frame(width: 200, height: 40)
        let root = UIRoot(content: VStack(alignment: .start, children: [button]))
        root.autoScale = 0.5
        root.layout(width: 100, height: 100)
        #expect(root.fitScale == 0.5)
        // The button's centre (100, 20) in points is drawn at (50, 10): click there.
        root.handle(.pointerDown(PointerEvent(x: 50, y: 10, button: .primary)), scale: 1)
        root.handle(.pointerUp(PointerEvent(x: 50, y: 10, button: .primary)), scale: 1)
        #expect(clicks == 1)
        #expect(root.scale == 0.5)
    }
}

@MainActor
@Suite struct InputTests {
    @Test func clickRunsTheAction() {
        var clicks = 0
        let button = Button("OK") { clicks += 1 }
        let root = UIRoot(content: VStack(alignment: .start, children: [button]))
        root.layout(width: 200, height: 100)
        let (x, y) = center(button)
        press(root, x, y)
        #expect(clicks == 1)
        // Releasing elsewhere cancels.
        root.handle(.pointerDown(PointerEvent(x: x, y: y, button: .primary)), scale: 1)
        #expect(button.isPressed)
        root.handle(.pointerUp(PointerEvent(x: 190, y: 90, button: .primary)), scale: 1)
        #expect(clicks == 1 && !button.isPressed)
    }

    @Test func pointerPositionsAreScaled() {
        var clicks = 0
        let button = Button("OK") { clicks += 1 }.frame(width: 50, height: 20)
        let root = UIRoot(content: VStack(alignment: .start, children: [button]))
        root.layout(width: 100, height: 100)
        root.handle(.pointerDown(PointerEvent(x: 80, y: 30, button: .primary)), scale: 2)  // (40, 15) in points
        root.handle(.pointerUp(PointerEvent(x: 80, y: 30, button: .primary)), scale: 2)
        #expect(clicks == 1)
    }

    @Test func hoverFollowsThePointer() {
        let a = Button("A") {}, b = Button("B") {}
        let root = UIRoot(content: HStack(children: [a, b]))
        root.layout(width: 300, height: 40)
        let (ax, ay) = center(a)
        root.handle(.pointerMove(PointerEvent(x: ax, y: ay, button: .none)), scale: 1)
        #expect(a.isHovered && !b.isHovered)
        root.handle(.pointerExit, scale: 1)
        #expect(!a.isHovered)
    }

    @Test func disabledControlsIgnoreInput() {
        let model = Model()
        let button = Button("OK") { model.count += 1 }.disabled { model.flag }
        let root = UIRoot(content: VStack(alignment: .start, children: [button]))
        model.flag = true
        root.layout(width: 200, height: 100)
        press(root, center(button).0, center(button).1)
        #expect(model.count == 0)
    }

    @Test func tabCyclesFocus() {
        let a = Button("A") {}, b = TextField(text: .constant("")), c = Toggle(isOn: .constant(false))
        let root = UIRoot(content: VStack(children: [a, Label("not focusable"), b, c]))
        root.layout(width: 200, height: 300)
        root.handle(.keyDown(.tab), scale: 1)
        #expect(root.focused === a && root.focusVisible)
        root.handle(.keyDown(.tab), scale: 1)
        #expect(root.focused === b)
        root.handle(.keyDown(.shiftLeft), scale: 1)
        root.handle(.keyDown(.tab), scale: 1)
        #expect(root.focused === a)
        root.handle(.keyUp(.shiftLeft), scale: 1)
        root.handle(.keyDown(.escape), scale: 1)
        #expect(root.focused == nil)
    }

    @Test func choicesWriteTheirBindings() {
        let model = Model()
        let choice = Choice(["A", "B", "C"], selection: Binding(model, \.choice)).frame(width: 300)
        let root = UIRoot(content: VStack(alignment: .start, children: [choice]))
        root.layout(width: 400, height: 100)
        let y = center(choice).1
        press(root, 250, y)  // third segment
        #expect(model.choice == 2)
        press(root, 50, y)
        #expect(model.choice == 0)
        // Arrows move the choice while focused, stopping at the ends.
        root.handle(.keyDown(.arrowLeft), scale: 1)
        #expect(model.choice == 0)
        root.handle(.keyDown(.arrowRight), scale: 1)
        root.handle(.keyDown(.arrowRight), scale: 1)
        root.handle(.keyDown(.arrowRight), scale: 1)
        #expect(model.choice == 2)
        root.handle(.keyDown(.home), scale: 1)
        #expect(model.choice == 0)
    }

    @Test func choiceBindsAnEnum() {
        enum Shape: CaseIterable { case circle, square, star }
        var shape = Shape.circle
        let choice = Choice(selection: Binding(get: { shape }, set: { shape = $0 }), style: .radio)
        #expect(choice.titles == ["circle", "square", "star"])
        let root = UIRoot(content: VStack(alignment: .start, children: [choice]))
        root.layout(width: 400, height: 200)
        // Radio rows: 18 or a line high, 6 apart. Click the third row's circle.
        let rowHeight = (choice.frame.height - 12) / 3
        press(root, choice.frame.x + 9, choice.frame.y + 2 * (rowHeight + 6) + rowHeight / 2)
        #expect(shape == .star)
        root.handle(.keyDown(.arrowUp), scale: 1)
        #expect(shape == .square)
    }

    @Test func togglesAndSlidersWriteTheirBindings() {
        let model = Model()
        let toggle = Toggle("Flag", isOn: Binding(model, \.flag))
        let slider = Slider(value: Binding(model, \.level), in: 0...10, step: 1).frame(width: 116)
        let root = UIRoot(content: VStack(alignment: .start, children: [toggle, slider]))
        root.layout(width: 300, height: 200)
        press(root, center(toggle).0, center(toggle).1)
        #expect(model.flag)
        // Thumb travel is 100 points (8-point radius each end): x = 8 + 30 is 30%.
        press(root, slider.frame.x + 8 + 30, center(slider).1)
        #expect(model.level == 3)
        root.handle(.keyDown(.arrowRight), scale: 1)  // the slider is focused now
        #expect(model.level == 4)
    }

    @Test func textFieldEditing() {
        let model = Model()
        var submitted = 0
        let field = TextField(text: Binding(model, \.name)) { submitted += 1 }
        let root = UIRoot(content: VStack(children: [field]))
        root.layout(width: 300, height: 100)
        press(root, center(field).0, center(field).1)
        #expect(root.focused === field)
        root.handle(.text("Helo"), scale: 1)
        root.handle(.keyDown(.arrowLeft), scale: 1)
        root.handle(.text("l"), scale: 1)
        #expect(model.name == "Hello")
        root.handle(.keyDown(.end), scale: 1)
        root.handle(.keyDown(.backspace), scale: 1)
        root.handle(.keyDown(.home), scale: 1)
        root.handle(.keyDown(.delete), scale: 1)
        #expect(model.name == "ell")
        root.handle(.text("\u{8}\n"), scale: 1)  // control characters are ignored
        #expect(model.name == "ell")
        root.handle(.keyDown(.enter), scale: 1)
        #expect(submitted == 1)
        // Clicking at the left edge puts the caret at the start.
        press(root, field.frame.x + 10, center(field).1)
        #expect(field.caret == 0)
        root.focus(nil)
    }
}

@MainActor
@Suite struct TextSelectionTests {
    let model = Model()
    let field: TextField
    let button = Button("OK") {}
    let root: UIRoot

    init() {
        model.name = "Hello"
        field = TextField(text: Binding(model, \.name))
        root = UIRoot(content: VStack(children: [field, button]))
        root.layout(width: 300, height: 100)
    }

    var y: Double { center(field).1 }
    /// The x of the boundary before character `i`.
    func x(_ i: Int) -> Double {
        field.frame.x + field.padding.left + field.theme.font.width(of: String(model.name.prefix(i)), size: field.theme.fontSize)
    }
    func pointer(_ x: Double) -> PointerEvent { PointerEvent(x: x, y: y, button: .primary) }
    func key(_ key: Key, shift: Bool = false) {
        if shift { root.handle(.keyDown(.shiftLeft), scale: 1) }
        root.handle(.keyDown(key), scale: 1)
        root.handle(.keyUp(key), scale: 1)
        if shift { root.handle(.keyUp(.shiftLeft), scale: 1) }
    }
    func drag(_ from: Double, _ to: Double) {
        root.handle(.pointerDown(pointer(from)), scale: 1)
        root.handle(.pointerMove(pointer(to)), scale: 1)
        root.handle(.pointerUp(pointer(to)), scale: 1)
    }

    @Test func firstClickSelectsAllThenClicksPlaceTheCaret() {
        root.multiClickInterval = .seconds(-1)  // no double-clicks
        press(root, x(2), y)
        #expect(field.selection == 0..<5)
        press(root, x(2), y)
        #expect(field.selection == 2..<2)
        press(root, center(button).0, center(button).1)
        press(root, x(2), y)
        #expect(field.selection == 0..<5)
        root.handle(.text("Bye"), scale: 1)
        #expect(model.name == "Bye" && field.selection == 3..<3)
    }

    @Test func doubleClickSelectsAll() {
        root.focus(field)
        press(root, x(2), y)
        #expect(root.clickCount == 1 && field.selection == 2..<2)
        press(root, x(2), y)
        #expect(root.clickCount == 2 && field.selection == 0..<5)
        press(root, x(5) + 40, y)  // too far away to count
        #expect(root.clickCount == 1 && field.selection == 5..<5)
    }

    @Test func draggingSelectsARange() {
        drag(x(1), x(4))  // even in the press that focuses the field
        #expect(field.selection == 1..<4)
        drag(x(3), field.frame.x - 50)  // backwards, past the edge
        #expect(field.selection == 0..<3 && field.caret == 0)
        key(.backspace)
        #expect(model.name == "lo" && field.selection == 0..<0)
    }

    @Test func aShakyFirstClickStillSelectsAll() {
        drag(x(2), x(2) + 2)
        #expect(field.selection == 0..<5)
    }

    @Test func shiftExtendsTheSelection() {
        root.focus(field)
        key(.arrowLeft, shift: true)
        key(.arrowLeft, shift: true)
        #expect(field.selection == 3..<5 && field.caret == 3)
        key(.arrowRight, shift: true)
        #expect(field.selection == 4..<5)
        key(.home, shift: true)
        #expect(field.selection == 0..<5 && field.caret == 0)
        key(.arrowRight)  // collapses to the right end
        #expect(field.selection == 5..<5)
        root.handle(.keyDown(.shiftLeft), scale: 1)
        press(root, x(2), y)
        root.handle(.keyUp(.shiftLeft), scale: 1)
        #expect(field.selection == 2..<5)
        key(.arrowLeft)
        #expect(field.selection == 2..<2)
        key(.end, shift: true)
        key(.delete)
        #expect(model.name == "He")
    }

    @Test func tabSelectsAllAndWindowFocusKeepsTheSelection() {
        key(.tab)
        #expect(field.selection == 0..<5)
        key(.arrowLeft)
        key(.arrowRight, shift: true)
        root.handle(.focusLost, scale: 1)
        root.handle(.focusGained, scale: 1)
        #expect(field.selection == 0..<1)
    }

    @Test func cutCopyPaste() {
        var clipboard = ""
        let previous = Clipboard.writer
        Clipboard.writer = { clipboard = $0 }
        defer { Clipboard.writer = previous }

        #expect(!root.handle(.edit(.copy), scale: 1))  // nothing focused: not used
        drag(x(1), x(3))
        #expect(root.handle(.edit(.copy), scale: 1))
        #expect(clipboard == "el" && model.name == "Hello" && field.selection == 1..<3)
        root.handle(.edit(.cut), scale: 1)
        #expect(clipboard == "el" && model.name == "Hlo" && field.selection == 1..<1)
        clipboard = "kept"
        root.handle(.edit(.copy), scale: 1)  // no selection: the clipboard stays
        root.handle(.edit(.cut), scale: 1)
        #expect(clipboard == "kept" && model.name == "Hlo")
        root.handle(.edit(.paste("one\r\ntwo\tthree\n")), scale: 1)
        #expect(model.name == "Hone two threelo" && field.caret == 14)
        field.selectAll()
        root.handle(.edit(.paste("new")), scale: 1)
        #expect(model.name == "new")
        root.focus(button)
        #expect(!root.handle(.edit(.paste("x")), scale: 1))
    }

    @Test func textShortenedByTheApp() {
        press(root, x(2), y)
        model.name = "Hi"
        root.handle(.text("!"), scale: 1)
        #expect(model.name == "!")
        model.name = ""
        key(.backspace)
        key(.arrowLeft, shift: true)
        #expect(field.selection == 0..<0)
    }
}

@MainActor
@Suite struct UpdateTests {
    @Test func forEachKeepsNodesForExistingItems() {
        let model = Model()
        let list = ForEach({ model.items }, id: \.self) { n in Button("\(n)") {} }
        let root = UIRoot(content: list)
        root.layout(width: 100, height: 300)
        let first = list.children.map { ObjectIdentifier($0) }
        root.focus(list.children[1])
        model.items = [3, 2, 4]
        root.setNeedsLayout()
        root.layout(width: 100, height: 300)
        let now = list.children.map { ObjectIdentifier($0) }
        #expect(now[0] == first[2] && now[1] == first[1] && now[2] != first[0])
        #expect(root.focused === list.children[1])  // item 2 kept its node and focus
        model.items = [4]
        root.setNeedsLayout()
        root.layout(width: 100, height: 300)
        #expect(root.focused == nil)  // removed with its node
    }

    @Test func observedChangesTriggerLayout() async {
        let model = Model()
        let label = Label { "Count \(model.count)" }
        let root = UIRoot(content: label)
        var frameRequests = 0
        root.onNeedsFrame = { frameRequests += 1 }
        root.layout(width: 200, height: 50)
        #expect(label.text == "Count 0" && !root.needsLayout)
        model.count = 5
        for _ in 0..<10 { await Task.yield() }  // the change is delivered on the main actor
        #expect(root.needsLayout && frameRequests > 0)
        root.layout(width: 200, height: 50)
        #expect(label.text == "Count 5")
    }

    @Test func layoutIsSkippedWhenNothingChanged() {
        let root = UIRoot(content: Label("Static"))
        root.layout(width: 100, height: 50)
        root.layout(width: 100, height: 50)
        #expect(root.layoutCount == 1)
        root.layout(width: 120, height: 50)
        #expect(root.layoutCount == 2)
    }

    @Test func dynamicRebuildsOnChange() async {
        let model = Model()
        let dynamic = Dynamic { if model.flag { Label("On") } else { Label("Off"); Label("Really") } }
        let root = UIRoot(content: dynamic)
        root.layout(width: 100, height: 100)
        #expect(dynamic.children.count == 2)
        model.flag = true
        for _ in 0..<10 { await Task.yield() }
        root.layout(width: 100, height: 100)
        #expect(dynamic.children.count == 1)
    }
}

/// Records the events it gets; can be told which ones to use.
@MainActor
final class Probe: Node {
    var events: [String] = []
    var uses: (InputEvent) -> Bool = { _ in true }
    var focusable = true
    override var isInteractive: Bool { true }
    override var acceptsFocus: Bool { focusable }

    override func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerEnter(let p): events.append("enter \(Int(p.x)),\(Int(p.y))")
        case .pointerExit: events.append("exit")
        case .pointerMove(let p): events.append("move \(Int(p.x)),\(Int(p.y))")
        case .pointerDown(let p): events.append("down \(Int(p.x)),\(Int(p.y)) \(p.button)")
        case .pointerUp(let p): events.append("up \(Int(p.x)),\(Int(p.y)) \(p.button)")
        case .keyDown(let k): events.append("keyDown \(k)")
        case .keyUp(let k): events.append("keyUp \(k)")
        case .text(let t): events.append("text \(t)")
        case .scroll(let s): events.append("scroll \(Int(s.dy))")
        default: break
        }
        return uses(event)
    }
}

@MainActor
@Suite struct RoutingTests {
    @Test func pointerEventsAreLocalWithEnterAndExit() {
        let a = Probe().frame(width: 50, height: 40), b = Probe().frame(width: 50, height: 40)
        let root = UIRoot(content: HStack(spacing: 0, children: [a, b]).padding(10))
        root.layout(width: 200, height: 60)
        // a at (10, 10), b at (60, 10); scale 2 means event pixels are twice the points.
        root.handle(.pointerMove(PointerEvent(x: 40, y: 40, button: .none)), scale: 2)
        root.handle(.pointerMove(PointerEvent(x: 140, y: 40, button: .none)), scale: 2)
        root.handle(.pointerExit, scale: 2)
        #expect(a.events == ["enter 10,10", "move 10,10", "exit"])
        #expect(b.events == ["enter 10,10", "move 10,10", "exit"])
    }

    @Test func aPressCapturesThePointerForAnyButton() {
        let a = Probe().frame(width: 50, height: 40), b = Probe().frame(width: 50, height: 40)
        let root = UIRoot(content: HStack(spacing: 0, children: [a, b]))
        root.layout(width: 200, height: 40)
        root.handle(.pointerDown(PointerEvent(x: 10, y: 10, button: .secondary)), scale: 1)
        root.handle(.pointerMove(PointerEvent(x: 70, y: 10, button: .none)), scale: 1)  // over b, but a has the pointer
        root.handle(.pointerUp(PointerEvent(x: 70, y: 10, button: .secondary)), scale: 1)
        #expect(a.events == ["enter 10,10", "down 10,10 secondary", "exit", "move 70,10", "up 70,10 secondary"])
        #expect(b.events == ["enter 20,10"])  // after the release, the hover moves to b
        #expect(root.hovered === b)
    }

    @Test func keysBubbleAndReleasesGoToTheirTaker() {
        let inner = Probe().frame(width: 50, height: 40)
        let outer = Probe(); outer.setChildren([inner]); outer.focusable = false
        let root = UIRoot(content: outer)
        root.layout(width: 100, height: 100)
        inner.uses = { if case .keyDown(.space) = $0 { return true } else { return false } }
        root.focus(inner)
        root.handle(.keyDown(.space), scale: 1)
        root.handle(.keyDown(.enter), scale: 1)   // inner doesn't use it: outer gets it
        inner.uses = { _ in false }
        root.handle(.keyUp(.space), scale: 1)     // still to inner, which took the press
        #expect(inner.events == ["keyDown Space", "keyDown Enter", "keyUp Space"])
        #expect(outer.events == ["keyDown Enter"])
    }

    @Test func tabPastTheEndIsUnused() {
        let a = Probe().frame(width: 50, height: 40), b = Probe().frame(width: 50, height: 40)
        a.uses = { _ in false }; b.uses = { _ in false }  // the focused node gets the first try at Tab
        let root = UIRoot(content: HStack(children: [a, b]))
        root.layout(width: 200, height: 40)
        #expect(root.handle(.keyDown(.tab), scale: 1) && root.focused === a)
        #expect(root.handle(.keyDown(.tab), scale: 1) && root.focused === b)
        #expect(!root.handle(.keyDown(.tab), scale: 1))  // so an enclosing UI can move on
        #expect(root.focused == nil)
        #expect(root.handle(.keyDown(.tab), scale: 1) && root.focused === a)  // starts over
    }

    @Test func losingFocusDeactivatesTheFocusedNode() {
        let a = Probe().frame(width: 50, height: 40)
        let root = UIRoot(content: a)
        root.layout(width: 100, height: 100)
        root.focus(a)
        root.handle(.focusLost, scale: 1)
        #expect(root.focused === a && !a.isFocused)
        #expect(!root.handle(.text("x"), scale: 1))
        root.handle(.focusGained, scale: 1)
        #expect(a.isFocused)
        root.handle(.text("x"), scale: 1)
        #expect(a.events == ["text x"])
    }

    @Test func overlaysBlockThePointerOnlyWhereThereIsSomething() {
        let panel = Node().frame(width: 50, height: 50).background(.white)
        let root = UIRoot(content: VStack(alignment: .start, children: [panel]))
        root.layout(width: 200, height: 200)
        #expect(root.blocksPointer(x: 20, y: 20))
        #expect(!root.blocksPointer(x: 150, y: 150))
    }
}

@MainActor
@Suite struct SizeSelectorTests {
    /// Wide: two 300-point panes side by side (needs 600). Narrow: the same sizes stacked.
    func make(_ rule: SizeSelector.Rule = .firstFit) -> (UIRoot, SizeSelector, wide: Node, narrow: Node) {
        let wide = HStack(spacing: 0, children: [Node().frame(width: 300, height: 40), Node().frame(width: 300, height: 40)])
        let narrow = VStack(spacing: 0, children: [Node().frame(width: 300, height: 40), Node().frame(width: 300, height: 40)])
        let selector = SizeSelector(rule) { wide; narrow }
        return (UIRoot(content: VStack { selector }), selector, wide, narrow)
    }

    @Test func firstFitPrefersTheEarlierOptionWhenItFits() {
        let (root, selector, wide, narrow) = make()
        root.layout(width: 800, height: 400)
        #expect(selector.selection == 0 && wide.parent === selector)
        root.layout(width: 500, height: 400)
        #expect(selector.selection == 1 && narrow.parent === selector && wide.parent == nil)
        #expect(selector.frame.height == 80)  // measured as the option shown
    }

    @Test func hysteresisNeedsSpareRoomToMoveUp() {
        let (root, selector, _, _) = make()
        root.layout(width: 500, height: 400)
        #expect(selector.selection == 1)
        root.layout(width: 605, height: 400)   // the wide one fits, but not with 16 to spare
        #expect(selector.selection == 1)
        root.layout(width: 620, height: 400)
        #expect(selector.selection == 0)
        root.layout(width: 601, height: 400)   // staying needs no spare room
        #expect(selector.selection == 0)
        root.layout(width: 590, height: 400)
        #expect(selector.selection == 1)
    }

    @Test func optionsKeepTheirNodesAndDropFocus() {
        let model = Model()
        let field = TextField(text: Binding(model, \.name))
        let wide = HStack { field.frame(width: 700) }
        let narrow = Label { "Hello, \(model.name)" }
        let selector = SizeSelector { wide; narrow }
        let root = UIRoot(content: VStack { selector })
        root.layout(width: 800, height: 400)
        root.focus(field)
        #expect(field.isFocused)

        model.name = "Ada"                    // read by the hidden option: it is prepared anyway
        root.layout(width: 400, height: 400)
        #expect(root.focused == nil && !field.isFocused)
        #expect(narrow.text == "Hello, Ada")
        root.layout(width: 800, height: 400)
        #expect(selector.children.first === wide && field.parent === wide)  // the same nodes come back
    }

    @Test func breakpointsPickByWidthWithHysteresis() {
        func pick(_ width: Double, current: Int) -> Int {
            SizeSelector.breakpointPick(width: width, minWidths: [900, 600], current: current, hysteresis: 16, count: 3)
        }
        #expect(pick(1000, current: 2) == 0)
        #expect(pick(700, current: 2) == 1)
        #expect(pick(500, current: 0) == 2)
        #expect(pick(610, current: 2) == 2)   // within the margin: stay
        #expect(pick(905, current: 1) == 1)
        #expect(pick(901, current: 0) == 0)   // staying needs no margin
    }

    @Test func customRuleIsClamped() {
        let (root, selector, _, _) = make(.custom { $0.width > 700 ? 0 : 5 })
        root.layout(width: 800, height: 400)
        #expect(selector.selection == 0)
        root.layout(width: 650, height: 400)  // fits, but the rule says otherwise (5, clamped to 1)
        #expect(selector.selection == 1)
    }
}

@MainActor
@Suite struct SlotTests {
    @Test func theLaidOutSlotHoldsTheNode() {
        let shared = Node().frame(height: 50)
        let wideSlot = Slot(shared).flex(), narrowSlot = Slot(shared)
        let selector = SizeSelector(.minWidths([600])) {
            HStack(spacing: 0, children: [Node().frame(width: 200), wideSlot])
            VStack(spacing: 0, children: [narrowSlot, Node().frame(height: 30)])
        }
        let root = UIRoot(content: VStack { selector })
        root.layout(width: 800, height: 400)
        #expect(shared.parent === wideSlot && wideSlot.children.count == 1)
        #expect(shared.frame == Rect(x: 200, y: 0, width: 600, height: 50))

        root.layout(width: 400, height: 400)
        #expect(shared.parent === narrowSlot && wideSlot.children.isEmpty)
        #expect(shared.frame == Rect(x: 0, y: 0, width: 400, height: 50))

        root.layout(width: 800, height: 400)
        #expect(shared.parent === wideSlot && narrowSlot.children.isEmpty)
    }
}
