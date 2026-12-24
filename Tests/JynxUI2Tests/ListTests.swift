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

    @Test func passesARowAtItsMiddle() {
        #expect(ListDrag.target(from: 0, y: 54, rows: rows) == 0)
        #expect(ListDrag.target(from: 0, y: 56, rows: rows) == 1)
        #expect(ListDrag.target(from: 0, y: 500, rows: rows) == 2)
        #expect(ListDrag.target(from: 2, y: 54, rows: rows) == 1)
        #expect(ListDrag.target(from: 2, y: -5, rows: rows) == 0)
    }

    @Test func staysPutAfterPassingATallerRow() {
        // The first row, dragged past the tall one with the pointer at 56: now the second.
        let after = [Rect(x: 0, y: 0, width: 50, height: 60), Rect(x: 0, y: 65, width: 50, height: 20), rows[2]]
        #expect(ListDrag.target(from: 1, y: 56, rows: after) == 1)
    }
}
