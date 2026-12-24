import Jynx
@testable import JynxUI2
import Testing

@MainActor
@Suite struct SizingTests {
    func box(_ width: Double, _ height: Double, stretch: Stretch = .fixed) -> UIElement<TestModel> {
        UIElement(Box(width: Extent(min: width, stretch: stretch), height: Extent(min: height)))
    }

    func arranged(_ element: UIElement<TestModel>, _ width: Double, _ height: Double) -> Junction {
        let layout = Layout(TestModel(), element)
        layout.arrange(in: Rect(x: 0, y: 0, width: width, height: height))
        return layout.root
    }

    @Test func gridColumnsAreAsWideAsTheirWidestCell() {
        let r = arranged(.grid(columns: 2, gap: 10, rowGap: 5, [box(20, 10), box(30, 20), box(40, 10), box(10, 10), box(5, 5)]), 200, 100)
            .children.map(\.rect)
        #expect(r[0] == Rect(x: 0, y: 5, width: 20, height: 10))  // centred in its row
        #expect(r[1] == Rect(x: 50, y: 0, width: 30, height: 20))
        #expect(r[2] == Rect(x: 0, y: 25, width: 40, height: 10))
        #expect(r[4] == Rect(x: 0, y: 40, width: 5, height: 5))  // the last row isn't full
    }

    @Test func aGridColumnStretchesIfACellDoes() {
        let r = arranged(.grid(columns: 2, gap: 10, [box(20, 10), box(30, 10, stretch: Stretch())]), 200, 100).children.map(\.rect)
        #expect(r[1] == Rect(x: 30, y: 0, width: 170, height: 10))
    }

    @Test func equalColumnsShareTheWidth() {
        let r = arranged(.grid(equalColumns: 4, gap: 0, [.empty, box(10, 10), box(20, 10), box(10, 10), box(10, 10)]), 200, 100)
            .children.map(\.rect)
        #expect(r[1] == Rect(x: 70, y: 0, width: 10, height: 10))  // centred in the second of four
        #expect(r[2] == Rect(x: 115, y: 0, width: 20, height: 10))
        #expect(r[4] == Rect(x: 20, y: 10, width: 10, height: 10))
    }

    @Test func anEmptyGridTakesNoSpace() {
        #expect(arranged(.vStack(gap: 0, [.grid(columns: 3, gap: 0, []), box(10, 10)]), 100, 100).children[1].rect.y == 0)
    }

    @Test func theFirstVersionThatFitsIsShown() {
        let ui: UIElement<TestModel> = .vStack(gap: 0, [.firstFitting([box(100, 10), box(60, 20), box(30, 30)]), box(5, 5)])
        // What is below moves according to the height of the version shown.
        for (width, y) in [(150.0, 10.0), (100, 10), (99, 20), (60, 20), (40, 30), (10, 30)] {
            #expect(arranged(ui, width, 100).children[1].rect.y == y)
        }
    }

    @Test func aLayoutFitsIfItsNarrowestVersionDoes() {
        let layout = Layout(TestModel(), .firstFitting([box(100, 10), box(30, 30)]))
        #expect(layout.arrange(in: Rect(x: 0, y: 0, width: 30, height: 30)))
        #expect(!layout.arrange(in: Rect(x: 0, y: 0, width: 29, height: 30)))
    }

    @Test func frameSetsASizeThatCanShrink() {
        let ui = box(20, 10).frame(width: 100, height: 40)
        #expect(arranged(.hStack(alignment: .start, [ui]), 200, 200).children[0].rect == Rect(x: 0, y: 0, width: 100, height: 40))
        #expect(arranged(.hStack(alignment: .start, [ui]), 50, 200).children[0].rect.width == 50)
        #expect(arranged(.hStack(alignment: .start, [ui]), 10, 200).children[0].rect.width == 20)
    }

    @Test func keepWidthStopsTextWrapping() {
        let text: UIElement<TestModel> = .text("several words here")
        let whole = TextFlow("several words here").width(children: []).preferred
        #expect(arranged(.hStack([text, box(10, 10)]), 60, 100).children[0].rect.width < whole)
        #expect(arranged(.hStack([text.keepWidth(), box(10, 10)]), 60, 100).children[0].rect.width == whole)
    }

    @Test func hStretchDividesARow() {
        let r = arranged(.hStack(gap: 0, [box(0, 10).hStretch(1), box(0, 10).hStretch(2)]), 90, 10).children.map(\.rect.width)
        #expect(r == [30, 60])
    }

    @Test func centeredAndAlign() {
        #expect(arranged(box(20, 10).centered(), 100, 50).children[0].rect == Rect(x: 40, y: 20, width: 20, height: 10))
        let r = arranged(.vStack([box(80, 10), box(20, 10).hAlign(.end)]), 100, 50).children[1].children[0].rect
        #expect(r.x == 80)
    }

    @Test func aBorderTakesNoSpaceAndCoversTheElement() {
        let root = arranged(.hStack(alignment: .start, [box(20, 10).border()]), 100, 50)
        #expect(root.children[0].children.map(\.rect) == Array(repeating: Rect(x: 0, y: 0, width: 20, height: 10), count: 2))
    }

    @Test func shrinksOnlyAsMuchAsItMust() {
        let layout = Layout(TestModel(), box(100, 10))
        func width(_ space: Double) -> Double {
            layout.arrange(in: Rect(x: 0, y: 0, width: space, height: 100), shrinkingTo: 0.5)
            return layout.root.rect.width  // the space, in the shrunken content's points
        }
        #expect(width(100) == 100)
        #expect(width(80) >= 100 && width(80) < 100.5)
        #expect(width(40) == 80)  // half size, and still too wide
        #expect(!layout.arrange(in: Rect(x: 0, y: 0, width: 40, height: 100), shrinkingTo: 0.5))
        #expect(layout.arrange(in: Rect(x: 0, y: 0, width: 80, height: 100), shrinkingTo: 0.5))
    }
}
