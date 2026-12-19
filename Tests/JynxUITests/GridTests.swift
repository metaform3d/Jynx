import Jynx2D
import JynxCore
@testable import JynxUI
import Testing

@MainActor
private func box(_ width: Double, _ height: Double) -> Node { Node().frame(width: width, height: height) }

/// A node with a natural size that still stretches (no fixed size).
@MainActor
private final class Natural: Node {
    let size: Size
    init(_ width: Double, _ height: Double) { size = Size(width: width, height: height); super.init() }
    override func measureContent(_ available: Size) -> Size { size }
}

@MainActor
@Suite struct GridTests {
    @Test func autoColumnsFitTheirWidestCell() {
        let a = box(40, 10), b = box(20, 30), c = box(70, 20), d = box(10, 10)
        let grid = Grid(columns: [.auto, .auto], columnSpacing: 5, rowSpacing: 4, alignment: .start, rowAlignment: .start) {
            a; b; c; d
        }
        let root = UIRoot(content: grid)
        root.layout(width: 500, height: 500)
        #expect(grid.measure(Size(width: .infinity, height: .infinity)) == Size(width: 70 + 5 + 20, height: 30 + 4 + 20))
        #expect(a.frame == Rect(x: 0, y: 0, width: 40, height: 10))
        #expect(b.frame == Rect(x: 75, y: 0, width: 20, height: 30))
        #expect(c.frame == Rect(x: 0, y: 34, width: 70, height: 20))
        #expect(d.frame == Rect(x: 75, y: 34, width: 10, height: 10))
    }

    @Test func flexColumnsShareTheRest() {
        let label = box(50, 10), field = Natural(10, 20), wide = Natural(10, 20), narrow = Natural(10, 20)
        let grid = Grid(columns: [.fixed(60), .flex(2), .flex(1)], columnSpacing: 10) { label; field; wide; narrow }
        let root = UIRoot(content: grid.padding(5))
        root.layout(width: 300, height: 200)
        // 300 - 10 padding - 60 fixed - 20 spacing = 210, split 2:1.
        #expect(grid.frame.width == 300)
        #expect(field.frame == Rect(x: 5 + 70, y: 5, width: 140, height: 20))
        #expect(wide.frame == Rect(x: 5 + 220, y: 5, width: 70, height: 20))
        #expect(label.frame.x == 5 && label.frame.width == 50)  // fixed width: not stretched
        #expect(label.frame.y == 5 + 5)  // centred in the 20-high row
        #expect(narrow.frame.y == 5 + 20 + 8)  // the next row
    }

    @Test func columnAndRowAlignment() {
        let a = Natural(20, 10), b = Natural(20, 10), tall = box(10, 40)
        let grid = Grid(columns: [.fixed(100, alignment: .end), .fixed(100, alignment: .center), .fixed(10)],
                        columnSpacing: 0, rowAlignment: .end) { a; b; tall }
        let root = UIRoot(content: grid)
        root.layout(width: 300, height: 100)
        #expect(a.frame == Rect(x: 80, y: 30, width: 20, height: 10))
        #expect(b.frame == Rect(x: 140, y: 30, width: 20, height: 10))
    }

    @Test func spansAndWrapping() {
        let header = Natural(10, 10).gridSpan(2), a = box(30, 10), b = box(30, 10), c = box(30, 10)
        let wide = Natural(10, 10).gridSpan(2)
        let grid = Grid(columns: [.fixed(40), .fixed(40)], columnSpacing: 4, rowSpacing: 0) { header; a; b; c; wide }
        let root = UIRoot(content: grid)
        root.layout(width: 300, height: 300)
        #expect(header.frame == Rect(x: 0, y: 0, width: 84, height: 10))
        #expect(a.frame.y == 10 && b.frame.y == 10)
        #expect(c.frame == Rect(x: 0, y: 20, width: 30, height: 10))  // fixed size: at the start, as in a stack
        // Doesn't fit beside `c`, so it starts the next row.
        #expect(wide.frame == Rect(x: 0, y: 30, width: 84, height: 10))
        #expect(grid.measure(Size(width: 300, height: 300)).height == 40)
    }

    @Test func hiddenChildrenTakeNoCell() {
        let a = box(10, 10), gone = box(10, 10).hidden(when: { true }), b = box(10, 10)
        let grid = Grid(columns: [.fixed(20), .fixed(20)], columnSpacing: 0) { a; gone; b }
        let root = UIRoot(content: grid)
        root.layout(width: 100, height: 100)
        #expect(b.frame.x == 20)  // second column, first row
        #expect(b.frame.y == a.frame.y)
    }

    @Test func flexRowsFillTheHeight() {
        let top = Natural(10, 10), bottom = Natural(10, 10)
        let grid = Grid(columns: [.flex()], rows: [.fixed(30), .flex()], rowSpacing: 10) { top; bottom }
        let root = UIRoot(content: grid)
        root.layout(width: 100, height: 200)
        #expect(top.frame.height == 10 && top.frame.y == 10)  // centred in 30
        #expect(bottom.frame.y == 40 + 75 && bottom.frame.height == 10)
        #expect(grid.frame.height == 200)
    }

    @Test func equalColumnsKeypad() {
        let keys = (0..<6).map { _ in Natural(10, 20) }
        let grid = Grid(equalColumns: 3, spacing: 10) { keys }
        let root = UIRoot(content: grid)
        root.layout(width: 320, height: 200)
        #expect(keys.map(\.frame.width) == Array(repeating: 100, count: 6))
        #expect(keys[4].frame == Rect(x: 110, y: 30, width: 100, height: 20))
    }

    @Test func labelsWrapInTheirColumn() {
        let label = Label("one two three four five six seven eight nine ten").wrap()
        let grid = Grid(columns: [.fixed(80), .flex()]) { label; Natural(10, 10) }
        let root = UIRoot(content: grid)
        root.layout(width: 400, height: 400)
        #expect(label.frame.width == 80)
        #expect(label.frame.height > 40)  // several lines
    }
}

@MainActor
@Suite struct DismissTests {
    func make(_ content: Node) -> (UIRoot, results: () -> [ModalResult]) {
        final class Log { var results: [ModalResult] = [] }
        let log = Log()
        let root = UIRoot(content: content)
        root.dismissModal = { log.results.append($0); return true }
        root.layout(width: 300, height: 200)
        return (root, { log.results })
    }

    @Test func buttonsDismissWithTheirResults() {
        let buttons = DismissButtons()
        let (root, results) = make(VStack(alignment: .start, children: [buttons]))
        #expect(buttons.cancel.frame.width == 30)
        press(root, center(buttons.ok).0, center(buttons.ok).1)
        press(root, center(buttons.cancel).0, center(buttons.cancel).1)
        #expect(results() == [.ok, .cancel])
    }

    @Test func disabledOKDoesNothing() {
        let buttons = DismissButtons().okDisabled { true }
        let (root, results) = make(VStack(alignment: .start, children: [buttons]))
        press(root, center(buttons.ok).0, center(buttons.ok).1)
        #expect(results().isEmpty)
    }

    @Test func escapeCancels() {
        let field = TextField(text: .constant(""))
        let (root, results) = make(VStack(children: [field]))
        root.focus(field)
        #expect(root.handle(.keyDown(.escape), scale: 1))
        #expect(results() == [.cancel])
    }

    @Test func escapeWithoutAModalClearsFocus() {
        let field = TextField(text: .constant(""))
        let root = UIRoot(content: VStack(children: [field]))
        root.dismissModal = { _ in false }  // in a UI that isn't shown as a modal
        root.layout(width: 300, height: 200)
        root.focus(field)
        #expect(root.handle(.keyDown(.escape), scale: 1))
        #expect(root.focused == nil)
    }
}

@MainActor
@Suite struct UsageErrorTests {
    func usageErrors(_ body: () -> Void) -> [String] {
        final class Log { var messages: [String] = [] }
        let log = Log()
        let previous = APIUsageErrors.handler
        APIUsageErrors.handler = { log.messages.append($0) }
        defer { APIUsageErrors.handler = previous }
        body()
        return log.messages
    }

    @Test func gridWithoutColumns() {
        var grid: Grid?
        let errors = usageErrors { grid = Grid(columns: []) { Node().frame(width: 10, height: 10) } }
        #expect(errors.count == 1)
        #expect(grid?.columns.count == 1)  // carries on with one column
    }

    @Test func sizeSelectorWithoutOptions() {
        var selector: SizeSelector?
        let errors = usageErrors { selector = SizeSelector {} }
        #expect(errors.count == 1)
        let root = UIRoot(content: selector!)
        root.layout(width: 100, height: 100)  // lays out (empty) instead of crashing
        #expect(selector?.options.count == 1)
    }
}

@MainActor
@Suite struct TextInputFrameTests {
    @Test func theFocusedTextFieldTakesText() {
        let field = TextField(text: .constant(""))
        let button = Button("OK") {}
        let root = UIRoot(content: VStack(alignment: .start, children: [field, button]))
        root.layout(width: 300, height: 200)
        #expect(root.textInputFrame == nil)
        press(root, center(field).0, center(field).1)
        #expect(root.textInputFrame == field.frame)
        press(root, center(button).0, center(button).1)  // a button doesn't take text
        #expect(root.textInputFrame == nil)
    }

    @Test func noneWhileTheUIIsInactive() {
        let field = TextField(text: .constant(""))
        let root = UIRoot(content: field)
        root.layout(width: 300, height: 200)
        root.focus(field)
        root.handle(.focusLost, scale: 1)
        #expect(root.textInputFrame == nil)
        root.handle(.focusGained, scale: 1)
        #expect(root.textInputFrame == field.frame)
    }
}
