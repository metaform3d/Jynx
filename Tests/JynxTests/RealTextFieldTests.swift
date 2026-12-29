@testable import Jynx
import Testing

@MainActor
private final class FieldLayer: Layer {
    var placement: any LayerPlacement = AnchoredPlacement(size: .fixed(width: 50, height: 20), offset: LayerOffset(x: 10, y: 5))
    var drawing: DrawStrategy { .nothing }
    var log: [String] = []
    var acceptsFocus: Bool { true }
    func handle(_ event: InputEvent) -> Bool {
        if case .focusGained = event { log.append("gained") }
        return false
    }
    func textFields(in geometry: LayerGeometry) -> [RealTextField] {
        var field = RealTextField(id: ObjectIdentifier(self), area: geometry.rect, visible: geometry.rect, font: .default, size: 14,
                                  padding: (0, 0), text: "", caretColor: .black, edit: { _ in }, scroll: { _ in })
        field.focus = { self.log.append("focus") }
        return [field]
    }
}

@MainActor
private final class PlainLayer: Layer {
    var placement: any LayerPlacement = AnchoredPlacement(size: .fixed(width: 200, height: 100), offset: LayerOffset(x: 100, y: 0))
    var drawing: DrawStrategy { .nothing }
}

@MainActor
@Suite struct RealTextFieldTests {
    @Test func fieldsAreFoundInsideGroupsWhereTheyAre() throws {
        let first = FieldLayer(), second = FieldLayer()
        let group = GroupLayer(frames: FrameScheduler(policy: .onDemand), context: nil, root: PlainLayer(), sublayers: [first, second])
        let stack = LayerStack(isActive: true)
        stack.area = Rect(x: 0, y: 0, width: 400, height: 400)
        stack.add(group)
        let fields = stack.textFields()
        #expect(fields.map(\.id) == [ObjectIdentifier(first), ObjectIdentifier(second)])
        #expect(fields.first?.area == Rect(x: 110, y: 5, width: 50, height: 20))
        first.log = []
        try #require(fields.first).focus()  // the keyboard goes to it in every stack around it
        #expect(first.log == ["gained", "focus"])
        #expect(stack.focused === group)
    }
}
