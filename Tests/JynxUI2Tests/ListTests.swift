import Jynx
@testable import JynxUI2
import Observation
import Testing

@Observable @MainActor
final class TestList: ListModel {
    var items: [TestModel]
    var behaviors: ListBehaviors = []
    init(_ titles: [String]) {
        items = titles.map { title in
            let model = TestModel()
            model.title = title
            return model
        }
    }
}

@Observable @MainActor
final class ListOwner {
    var list = TestList(["a", "b", "c"])
}

@MainActor
@Suite struct ListTests {
    let owner = ListOwner()
    let area = Rect(x: 0, y: 0, width: 200, height: 300)
    let row: UIElement<TestModel> = UIElement(Box(width: Extent(min: 20), height: Extent(min: 20)))

    func make() -> Layout<ListOwner> { Layout(owner, .vStack([.list(row, \.list, gap: 5)])) }

    func rows(_ layout: Layout<ListOwner>) -> [Junction] {
        layout.arrange(in: area)
        return layout.root.children[0].children[0].children
    }

    @Test func rowsFollowTheirItems() {
        let layout = make()
        let before = rows(layout)
        #expect(before.map(\.rect.y) == [0, 25, 50])
        owner.list.items.swapAt(0, 2)
        owner.list.items.remove(at: 1)
        owner.list.items.append(TestModel())
        let after = rows(layout)
        #expect(after.count == 3)
        #expect(after[0] === before[2] && after[1] === before[0])
        #expect(!before.contains { $0 === after[2] })
        #expect(after.map(\.rect.y) == [0, 25, 50])
    }

    @Test func behaviorsMakeRoomBesideTheRows() {
        let layout = make()
        let style = ListStyle(.light)
        #expect(rows(layout)[0].rect.x == 0)
        owner.list.behaviors = [.move, .delete]
        #expect(rows(layout)[0].rect.x == style.gripWidth)
        #expect(layout.root.children[0].rect.width == style.gripWidth + 20 + style.deleteWidth)
    }

    @Test func anotherListReplacesAllRows() {
        let layout = make()
        let before = rows(layout)
        owner.list = TestList(["x"])
        let after = rows(layout)
        #expect(after.count == 1 && !before.contains { $0 === after[0] })
    }

    @Test func aRepeatedItemGetsOneRow() {
        owner.list.items.append(owner.list.items[0])
        #expect(rows(make()).count == 3)
    }

    @Test func emptyListsTakeNoSpace() {
        owner.list.items = []
        let layout = make()
        #expect(rows(layout).isEmpty)
        #expect(layout.root.children[0].rect.height == 0)
    }

    @Test func movingWithinAnArray() {
        let list = owner.list, a = list.items[0], b = list.items[1], c = list.items[2]
        func isOrder(_ order: [TestModel]) -> Bool { list.items.elementsEqual(order, by: ===) }
        list.items.move(a, to: 2)
        #expect(isOrder([b, c, a]))
        list.items.move(a, to: 1)
        #expect(isOrder([b, a, c]))
        list.items.remove(a)
        #expect(isOrder([b, c]))
    }
}

@Suite struct ListDragTests {
    /// Rows 20, 60 and 20 high, 5 apart.
    let rows = [Rect(x: 0, y: 0, width: 50, height: 20), Rect(x: 0, y: 25, width: 50, height: 60),
                Rect(x: 0, y: 90, width: 50, height: 20)]

    @Test func theGapChangesAtTheMiddleOfARow() {
        let gaps = [-5.0, 9, 11, 54, 56, 99, 101, 500].map { ListDrag.gap(at: $0, rows: rows) }
        #expect(gaps == [0, 0, 1, 1, 2, 2, 3, 3])
        #expect((0...3).map { ListDrag.y(ofGap: $0, rows: rows) } == [0, 22.5, 87.5, 110])
        #expect(ListDrag.gap(at: 5, rows: []) == 0)
    }

    @Test func theGapsBesideARowLeaveItThere() {
        #expect((0...3).map { ListDrag.target(from: 1, gap: $0) } == [0, nil, nil, 2])
        #expect((0...3).map { ListDrag.target(from: 0, gap: $0) } == [nil, nil, 1, 2])
    }

    @Test func scrollsOnlyTowardTheEdgeItIsNear() {
        func speed(_ y: Double, from start: Double) -> Double { ListDrag.speed(at: y, from: start, area: 100..<400) }
        #expect(speed(250, from: 200) == 0)
        #expect(speed(380, from: 200) == ListDrag.topSpeed / 2)
        #expect(speed(420, from: 200) == ListDrag.topSpeed)  // a little outside
        #expect(speed(120, from: 200) == -ListDrag.topSpeed / 2)
        #expect(speed(380, from: 385) == 0)  // picked up there, and moving away
        #expect(speed(390, from: 385) > 0)
        #expect(ListDrag.speed(at: 5, from: 0, area: 0..<0) == 0)
    }
}
