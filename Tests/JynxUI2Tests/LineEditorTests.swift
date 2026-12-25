import Jynx
@testable import JynxUI2
import Testing

@Suite struct LineEditorTests {
    /// An editor with its text, for typing into.
    struct Line {
        var editor = LineEditor()
        var text: String
        init(_ text: String, caret: Int) { self.text = text; editor.move(to: caret) }
        mutating func type(_ new: String) { editor.replace(with: new, in: &text) }
        mutating func key(_ key: Key, shift: Bool = false) { _ = editor.handle(key, shift: shift, in: &text) }
    }

    @Test func typingGoesInAtTheCaret() {
        var line = Line("held", caret: 3)
        line.type("lo wor")
        line.type("l")
        #expect(line.text == "hello world")
        #expect(line.editor.caret == 10)
    }

    @Test func backspaceAndDelete() {
        var line = Line("abcd", caret: 2)
        line.key(.backspace)
        #expect(line.text == "acd" && line.editor.caret == 1)
        line.key(.delete)
        #expect(line.text == "ad" && line.editor.caret == 1)
        line.key(.home)
        line.key(.backspace)
        line.key(.end)
        line.key(.delete)
        #expect(line.text == "ad")  // nothing there to remove
    }

    @Test func shiftSelectsAndTypingReplaces() {
        var line = Line("one two", caret: 7)
        for _ in 0..<3 { line.key(.arrowLeft, shift: true) }
        #expect(line.editor.selection == 4..<7)
        #expect(line.editor.selectedText(in: line.text) == "two")
        line.type("2")
        #expect(line.text == "one 2" && line.editor.selection == 5..<5)
    }

    @Test func arrowsCollapseASelectionToItsEnds() {
        var line = Line("abc", caret: 0)
        line.editor.selectAll(of: line.text)
        line.key(.arrowLeft)
        #expect(line.editor.selection == 0..<0)
        line.editor.selectAll(of: line.text)
        line.key(.arrowRight)
        #expect(line.editor.selection == 3..<3)
    }

    @Test func pastedLinesAreJoined() {
        var line = Line("", caret: 0)
        line.type("one\ntwo\tthree\u{7}")
        #expect(line.text == "one two three")
    }

    @Test func typedSpacesAreKept() {
        var line = Line("ab", caret: 1)
        line.type(" ")
        #expect(line.text == "a b")
    }

    @Test func clampsWhenTheTextGetsShorter() {
        var line = Line("a long text", caret: 11)
        line.text = "ab"
        line.editor.clamp(to: line.text)
        #expect(line.editor.selection == 2..<2)
    }

    @Test func otherKeysArentTaken() {
        var editor = LineEditor(), text = "a"
        let used = editor.handle(.tab, shift: false, in: &text)
        #expect(!used)
    }
}

@Suite @MainActor struct ScrollArrangementTests {
    @Test func showsAPartByScrollingAsLittleAsNeeded() {
        func offset(_ part: Range<Double>, from old: Double) -> Double {
            ScrollArrangement.offset(showing: part, from: old, height: 100, contentHeight: 300)
        }
        #expect(offset(60..<80, from: 50) == 50)  // in view
        #expect(offset(150..<170, from: 0) == 78)  // below: 8 left under it
        #expect(offset(40..<60, from: 120) == 32)  // above
        #expect(offset(0..<20, from: 120) == 0)
        #expect(offset(280..<300, from: 0) == 200)
        #expect(offset(100..<280, from: 0) == 92)  // too tall: its top
    }

    let content = [Extent(min: 300)]

    @Test func contentKeepsItsHeightAndMovesUp() {
        #expect(ScrollArrangement(offset: 0).placeY(in: 100, children: content) == [Segment(start: 0, length: 300)])
        #expect(ScrollArrangement(offset: 50).placeY(in: 100, children: content) == [Segment(start: -50, length: 300)])
    }

    @Test func stopsAtTheEnds() {
        #expect(ScrollArrangement(offset: 500).placeY(in: 100, children: content)[0].start == -200)
        #expect(ScrollArrangement(offset: 50).placeY(in: 400, children: content)[0].start == 0)  // it all fits
    }

    @Test func givesWayInAColumn() {
        let layout = Layout(TestModel(), .vStack(gap: 0, [
            UIElement<TestModel>(Box(width: Extent(min: 10), height: Extent(min: 300))).scrolling(),
            UIElement<TestModel>(Box(width: Extent(min: 10), height: Extent(min: 20))),
        ]))
        #expect(layout.arrange(in: Rect(x: 0, y: 0, width: 100, height: 100)))
        #expect(layout.root.children.map(\.rect.height) == [80, 20])
        layout.arrange(in: Rect(x: 0, y: 0, width: 100, height: 500))
        #expect(layout.root.children.map(\.rect.height) == [480, 20])
    }
}
