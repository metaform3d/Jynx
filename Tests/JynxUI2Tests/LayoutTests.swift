import Jynx
@testable import JynxUI2
import Observation
import Testing

@Observable @MainActor
final class TestModel {
    var title = "short"
    var count = 0
    var names = ["a", "b"]
}

@Observable @MainActor
final class PairModel {
    var current: TestModel
    var previous: TestModel?
    init(_ current: TestModel) { self.current = current }
}

extension TestModel {
    var hasCount: Bool { count > 0 }
    var heading: String { "\(title), \(names[0])" }
}

@Suite struct ExtentTests {
    @Test func slackGoesToTheHighestRankByCount() {
        let parts = [Extent(min: 10), Extent(min: 10, stretch: Stretch(rank: 1)),
                     Extent(min: 10, stretch: Stretch(rank: 2, count: 1)), Extent(min: 10, stretch: Stretch(rank: 2, count: 3))]
        #expect(parts.divide(80, gap: 0).map(\.length) == [10, 10, 20, 40])
    }

    @Test func gapsSeparateTheParts() {
        let parts = [Extent(min: 20), Extent(min: 20), Extent(min: 20)]
        #expect(parts.stacked(gap: 5).min == 70)
        #expect(parts.divide(70, gap: 5).map(\.start) == [0, 25, 50])
    }

    @Test func belowPreferredEachShrinksTowardItsMinimum() {
        let parts = [Extent(min: 10, preferred: 30), Extent(min: 50, preferred: 50), Extent(min: 0, preferred: 60)]
        #expect(parts.divide(100, gap: 0).map(\.length) == [20, 50, 30])  // half way
    }

    @Test func neverBelowTheMinimum() {
        let parts = [Extent(min: 30, stretch: Stretch()), Extent(min: 30, preferred: 40)]
        #expect(parts.divide(10, gap: 0).map(\.length) == [30, 30])
    }
}

@MainActor
@Suite struct LayoutTests {
    func box(_ width: Double, _ height: Double) -> UIElement<TestModel> {
        UIElement(Box(width: Extent(min: width), height: Extent(min: height)))
    }

    /// The rects of the root's children (or of the child at `path`'s children).
    func rects(_ element: UIElement<TestModel>, _ width: Double, _ height: Double, path: [Int] = []) -> [Rect] {
        let layout = Layout(TestModel(), element)
        layout.arrange(in: Rect(x: 0, y: 0, width: width, height: height))
        return path.reduce(layout.root) { $0.children[$1] }.children.map(\.rect)
    }

    @Test func spacerPushesToTheEdge() {
        let r = rects(.hStack(gap: 10, [box(20, 20), .hSpacer(), box(20, 40)]), 200, 40)
        #expect(r[0] == Rect(x: 0, y: 10, width: 20, height: 20))
        #expect(r[2] == Rect(x: 180, y: 0, width: 20, height: 40))
    }

    @Test func stretchPassesUpThroughStacks() {
        // The row holds a spacer, so it takes the column's whole width.
        let r = rects(.vStack([box(20, 20), .hStack([box(20, 20), .hSpacer(), box(20, 20)])]), 200, 100, path: [1])
        #expect(r[2].maxX == 200)
    }

    @Test func aRowsSpacerDoesNotStretchItsHeight() {
        let r = rects(.vStack(gap: 5, [box(20, 20), .hStack([box(20, 20), .hSpacer()])]), 200, 100)
        #expect(r[1] == Rect(x: 0, y: 25, width: 200, height: 20))
    }

    @Test func paddingIsAnElementAroundTheElement() {
        let element = box(20, 20).padding(EdgeInsets(top: 1, left: 2, bottom: 3, right: 4))
        #expect(rects(.hStack(alignment: .start, [element]), 100, 100) == [Rect(x: 0, y: 0, width: 26, height: 24)])
        #expect(rects(.hStack(alignment: .start, [element]), 100, 100, path: [0]) == [Rect(x: 2, y: 1, width: 20, height: 20)])
    }

    @Test func wrappedTextGetsTallerAsItGetsNarrower() {
        let text = "several words that need more than one line", line = Font.default.metrics(size: 14).lineHeight
        let ui = UIElement<TestModel>.vStack(gap: 0, [.text(text), box(10, 10)])
        let wide = rects(ui, 1000, 500), narrow = rects(ui, 120, 500)
        #expect(wide[0].height == line)
        #expect(narrow[0].height >= 2 * line)
        #expect(narrow[1].y == narrow[0].maxY)  // what's below moves down
    }

    @Test func textAtItsPreferredWidthStaysOnOneLine() {
        let flow = TextFlow("a few words here")
        #expect(flow.lines(at: flow.width(children: []).preferred) == ["a few words here"])
    }

    @Test func reportsWhetherItFits() {
        let layout = Layout(TestModel(), .hStack(gap: 10, [box(50, 20), box(50, 20)]))
        #expect(layout.arrange(in: Rect(x: 0, y: 0, width: 110, height: 20)))
        #expect(!layout.arrange(in: Rect(x: 0, y: 0, width: 109, height: 20)))
        #expect(!layout.arrange(in: Rect(x: 0, y: 0, width: 110, height: 19)))
    }

    @Test func textFromTheModelIsLaidOutAgainWhenItChanges() {
        let model = TestModel()
        let layout = Layout(model, .vStack([.text(\.heading), .text(\.names[1])]))
        let area = Rect(x: 0, y: 0, width: 500, height: 100)
        layout.arrange(in: area)
        let before = layout.root.children.map(\.rect.width)
        layout.arrange(in: area)
        #expect(layout.layoutCount == 1)  // nothing changed

        model.names[0] = "a much longer name"  // read through `heading`
        layout.arrange(in: area)
        #expect(layout.layoutCount == 2)
        #expect(layout.root.children[0].rect.width > before[0])
        #expect(layout.root.children[1].rect.width == before[1])
    }

    @Test func valuesOnlyControlsReadDontCauseALayout() {
        let model = TestModel()
        let layout = Layout(model, .vStack([.text(\.title), box(10, 10).enable(\.hasCount)]))
        let area = Rect(x: 0, y: 0, width: 500, height: 100)
        layout.arrange(in: area)
        model.count += 1
        layout.arrange(in: area)
        #expect(layout.layoutCount == 1)
    }

    @Test func hiddenElementsTakeNoSpaceAndNoGap() {
        let model = TestModel()
        let layout = Layout(model, .vStack(gap: 10, [box(20, 20), box(20, 20).show(\.hasCount), box(20, 20)]))
        let area = Rect(x: 0, y: 0, width: 100, height: 100)
        layout.arrange(in: area)
        #expect(layout.root.children[2].rect.y == 30)
        model.count = 1
        layout.arrange(in: area)
        #expect(layout.root.children[2].rect.y == 60)
        #expect(layout.root.children[1].rect.y == 30)
    }

    @Test func aLayoutInsideAnotherFollowsItsOwnModel() {
        let outer = TestModel(), inner = TestModel()
        let part = Layout(inner, .hStack(gap: 0, [.text(\.title), box(10, 10)]))
        let layout = Layout(outer, .vStack(gap: 10, [.text(\.title), .layout(part), box(20, 20)]))
        let area = Rect(x: 0, y: 0, width: 500, height: 200)
        layout.arrange(in: area)
        func innerText() -> Rect { layout.root.children[1].children[0].children[0].rect }
        let before = innerText(), outerText = layout.root.children[0].rect
        #expect(before.y == outerText.maxY + 10)

        inner.title = "a much longer title"
        layout.arrange(in: area)
        #expect(layout.layoutCount == 2)
        #expect(innerText().width > before.width)
        #expect(layout.root.children[0].rect == outerText)
    }

    @Test func aLayoutCanBeUsedInSeveralPlaces() {
        let outer = TestModel()
        let part = Layout(TestModel(), box(30, 20))
        let layout = Layout(outer, .vStack(gap: 10, [.layout(part), .layout(part).show(\.hasCount), .layout(part).padding(5)]))
        let area = Rect(x: 0, y: 0, width: 100, height: 200)
        layout.arrange(in: area)
        #expect(layout.root.children[0].rect == Rect(x: 0, y: 0, width: 30, height: 20))
        #expect(layout.root.children[2].rect == Rect(x: 0, y: 30, width: 40, height: 30))
        outer.count = 1  // the outer model decides whether the second is there
        layout.arrange(in: area)
        #expect(layout.root.children[1].rect.y == 30)
        #expect(layout.root.children[2].rect.y == 60)
    }

    @Test func aLayoutForATypeFollowsItsKeyPath() {
        let short = TestModel(), long = TestModel()
        long.title = "a much longer title"
        let pair = PairModel(short)
        let row: UIElement<TestModel> = .hStack(gap: 0, [.text(\.title), box(10, 10)])
        let layout = Layout(pair, .vStack(gap: 10, [.layout(row, \.previous), .layout(row, \.current)]))
        let area = Rect(x: 0, y: 0, width: 500, height: 200)
        func text(_ i: Int) -> Rect { layout.root.children[i].children[0].children[0].rect }

        layout.arrange(in: area)  // no previous one: it isn't there
        #expect(text(1).y == 0)
        let shortWidth = text(1).width

        pair.previous = pair.current
        pair.current = long
        layout.arrange(in: area)
        #expect(text(0).width == shortWidth)
        #expect(text(1).y == text(0).maxY + 10)
        #expect(text(1).width > shortWidth)

        // The old object no longer matters to the second row, but the new one does.
        long.title = "x"
        layout.arrange(in: area)
        #expect(text(1).width < shortWidth)

        pair.previous = nil
        layout.arrange(in: area)
        #expect(text(1).y == 0)
    }

    @Test func hiddenElementsDontReadTheModel() {
        let model = TestModel()
        model.names = []  // so reading names[0] would crash
        let layout = Layout(model, .vStack([.text(\.names[0]).show(\.hasCount)]))
        #expect(layout.arrange(in: Rect(x: 0, y: 0, width: 100, height: 100)))
    }
}
