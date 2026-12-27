import Jynx
@testable import JynxUI
import Observation
import Testing

extension StyleTag {
    fileprivate static let page = StyleTag("page")
    fileprivate static let tight = StyleTag("tight")
    fileprivate static let title = StyleTag("title")
    fileprivate static let tall = StyleTag("tall")
}

@Observable @MainActor
private final class StyledModel {
    var isTight = false
    var isLarge = false
    var title = "title"
    var isForTouch: Bool?
    var sheet: StyleSheet {
        var sheet = StyleSheet()
        sheet.add(.page) { $0.padding = EdgeInsets(horizontal: 20, vertical: 10); $0.gap = Size(width: 5, height: 14) }
        sheet.add(.tight) { $0.gap = .zero }
        sheet.add(.title) { [isLarge] in $0.text.size = isLarge ? 40 : 20 }
        sheet.add(.tall) { $0.minSize = Size(width: 50, height: 44) }
        sheet.addForTouch(.tall) { $0.minSize.height = 60 }
        sheet.isForTouch = isForTouch
        return sheet
    }
}

/// Where tags end up in a live layout.
@MainActor
@Suite struct StyledLayoutTests {
    private let model = StyledModel()

    private func box(_ width: Double, _ height: Double, stretch: Stretch = .fixed) -> UIElement<StyledModel> {
        UIElement(Box(width: Extent(min: width, stretch: stretch), height: Extent(min: height, stretch: stretch)))
    }

    private func arranged(_ element: UIElement<StyledModel>) -> Layout<StyledModel> {
        let layout = Layout(model, style: \.sheet, element)
        arrange(layout)
        return layout
    }

    private func arrange(_ layout: Layout<StyledModel>) { layout.arrange(in: Rect(x: 0, y: 0, width: 300, height: 200)) }

    @Test func aStackTakesPaddingAndGapFromItsTag() {
        let column = arranged(.vStack(.page, [box(10, 10), box(10, 10)])).root.children.map(\.rect)
        #expect(column == [Rect(x: 20, y: 10, width: 10, height: 10), Rect(x: 20, y: 34, width: 10, height: 10)])
        let row = arranged(.hStack(.page, alignment: .start, [box(10, 10), box(10, 10)])).root.children.map(\.rect)
        #expect(row == [Rect(x: 20, y: 10, width: 10, height: 10), Rect(x: 35, y: 10, width: 10, height: 10)])
    }

    @Test func aGridUsesBothGaps() {
        let cells = arranged(.grid(columns: 2, (0..<4).map { _ in box(10, 10) }).tag(.page)).root.children.map(\.rect)
        #expect(cells[3] == Rect(x: 35, y: 34, width: 10, height: 10))
    }

    @Test func aHandDrawnButtonGetsItsSizeFromTheSheet() {
        struct Face: ButtonFace {
            func draw(_ model: StyledModel, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {}
        }
        let layout = arranged(.vStack(alignment: .start, [.button(Face()) { _ in }.tag(.tall)]))
        #expect(layout.root.children[0].rect == Rect(x: 0, y: 0, width: 50, height: 44))
        model.isForTouch = true
        arrange(layout)
        #expect(layout.root.children[0].rect == Rect(x: 0, y: 0, width: 50, height: 60))
    }

    @Test func aLayoutFollowsTheDeviceWhenTouchIsSwitched() {
        defer { OnScreenKeyboard.isLikely = false }
        let layout = arranged(.vStack(alignment: .start, [box(10, 10).tag(.tall)]))
        #expect(layout.root.children[0].rect.height == 44)
        OnScreenKeyboard.isLikely = true
        arrange(layout)
        #expect(layout.root.children[0].rect.height == 60)
        OnScreenKeyboard.isLikely = false
        arrange(layout)
        #expect(layout.root.children[0].rect.height == 44)
    }

    @Test func aStretchedButtonHasItsTitleInTheMiddle() {
        let row = arranged(.vStack(alignment: .stretch, [.button("OK") { _ in }, .button("Longer") { _ in }.frame(width: 200)])).root
        let button = row.children[0], title = button.children[0]
        #expect(button.rect.width == 300)
        #expect(title.rect.width < 50)
        #expect(abs(title.rect.x + title.rect.width / 2 - 150) < 0.01)
    }

    @Test func aStackInsideATaggedOneHasTheOrdinaryGap() {
        let inner = arranged(.vStack(.page, [.hStack([box(10, 10), box(10, 10)])])).root.children[0].children.map(\.rect)
        #expect(inner == [Rect(x: 20, y: 10, width: 10, height: 10), Rect(x: 38, y: 10, width: 10, height: 10)])
    }

    @Test func aTagGoesOnTheStackItself() {
        let root = arranged(.vStack(.page, [box(10, 10), box(10, 10)]).tag(.tight)).root
        #expect(root.children.map(\.rect.y) == [10, 20])  // the padding of `page`, the gap of `tight`
    }

    @Test func aGapInTheLayoutGoesBeforeTheSheets() {
        let root = arranged(.vStack(gap: 3, [box(10, 10), box(10, 10)]).tag(.page)).root
        #expect(root.children.map(\.rect.y) == [10, 23])
    }

    @Test func textSizePassesDownToText() {
        func height(_ element: UIElement<StyledModel>) -> Double { arranged(.vStack([element])).root.children[0].rect.height }
        let large = height(.text("a", .title))
        #expect(large > height(.text("a")))
        #expect(height(.vStack(.title, [.hStack([.text(\.title)])])) == large)
        #expect(height(.vStack(.title, [.layout(Layout(model, .text("a")))])) == large)
    }

    @Test func aTagThatDependsOnTheModel() {
        let layout = arranged(.vStack([box(10, 10), box(10, 10)]).tag(.tight, when: \.isTight))
        #expect(layout.root.children[1].rect.y == 18)
        model.isTight = true
        arrange(layout)
        #expect(layout.root.children[1].rect.y == 10)
    }

    @Test func aNewStyleSheetLaysOutAgain() {
        let layout = arranged(.vStack([.text("a", .title), box(10, 10)]))
        let y = layout.root.children[1].rect.y
        arrange(layout)
        #expect(layout.layoutCount == 1)
        model.isLarge = true
        arrange(layout)
        #expect(layout.layoutCount == 2)
        #expect(layout.root.children[1].rect.y > y)
    }

    @Test func aMinimumSizeCentresWhatIsInIt() {
        let small = arranged(.hStack(alignment: .start, [box(10, 10).tag(.tall)])).root.children[0]
        #expect(small.rect == Rect(x: 0, y: 0, width: 50, height: 44))
        #expect(small.children[0].rect == Rect(x: 20, y: 17, width: 10, height: 10))
        let large = arranged(.hStack(alignment: .start, [box(80, 60).tag(.tall)])).root.children[0]
        #expect(large.rect == Rect(x: 0, y: 0, width: 80, height: 60))
        #expect(large.children[0].rect == large.rect)
    }

    @Test func whatStretchesFillsAMinimumSize() {
        let root = arranged(.hStack(alignment: .start, [box(10, 10, stretch: Stretch()).tag(.tall)])).root.children[0]
        #expect(root.children[0].rect == root.rect)
    }

    @Test func aButtonTakesItsSizeFromTheSheet() {
        // Tags after it are the button's own too, so they can change its padding.
        let button = arranged(.hStack(alignment: .start, [.button("a") { _ in }.tag(.tall)])).root.children[0]
        let title = button.children[0].rect
        #expect(button.rect.height == 44)
        #expect(button.rect.width == max(50, title.width + 28))
        #expect(title.y == (44 - title.height) / 2)
        #expect(title.x == (button.rect.width - title.width) / 2)
    }

    @Test func controlsTakeTheirSizesFromTheSheet() {
        func size(_ control: UIElement<StyledModel>) -> Size { arranged(.hStack(alignment: .start, [control])).root.children[0].rect.size }
        #expect(size(.toggle(\.isTight)) == Size(width: 20, height: 20))
        #expect(size(.toggle(\.isTight).tag(.tall)) == Size(width: 50, height: 44))
        #expect(size(.toggle(\.isTight, look: .switch)) == Size(width: 36, height: 20))
        #expect(size(.dismiss(.ok).tag(.tall)) == Size(width: 50, height: 44))
        #expect(size(.textField(\.title).tag(.title)).height > size(.textField(\.title)).height)
    }

    @Test func aTagTheSheetDoesNotHaveIsReported() {
        let missing = StyleTag("missing on purpose"), hidden = StyleTag("not used yet")
        _ = arranged(.vStack(.page, [.text("a", missing), .text("b").tag(hidden, when: \.isTight)]))
        #if DEBUG
        #expect(UnknownTags.reported.contains(missing))
        #endif
        #expect(!UnknownTags.reported.contains(hidden))
        #expect(!UnknownTags.reported.contains(.page))
    }
}
