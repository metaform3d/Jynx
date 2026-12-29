import Jynx
@testable import JynxUI
import Observation
import Testing

@Observable @MainActor
final class FormModel {
    var name = "Hello"
    var isOn = false
    var level = 0.0
    var size = 10
    var submitted = 0
}

/// What controls do to the model, given events directly.
@MainActor
@Suite struct ControlTests {
    private let model = FormModel()

    private func context(_ tag: StyleTag) -> LayerContext<FormModel> {
        let model = model, sheet = StyleSheet(.light)
        return LayerContext(findApp: { fatalError("there is no app") }, findModel: { model }, isEnabled: { true }, sheet: { sheet },
                            layoutStyle: { sheet.style([tag]) }, scroll: nil, place: { .zero }, outerStates: { [] })
    }

    private func press(_ layer: any Layer, x: Double, in rect: Rect) {
        let geometry = LayerGeometry(rect: rect), p = PointerEvent(x: x, y: rect.height / 2, button: .primary)
        _ = layer.handle(.pointerDown(p), in: geometry)
        _ = layer.handle(.pointerUp(p), in: geometry)
    }

    @Test func aToggleFlipsItsValue() {
        let context = context(.checkbox)
        let toggle = BooleanControl(context, context.binding(\.isOn), look: .checkbox)
        press(toggle, x: 10, in: Rect(x: 0, y: 0, width: 20, height: 20))
        #expect(model.isOn)
        _ = toggle.handle(.keyDown(.space), in: LayerGeometry(rect: .zero))
        _ = toggle.handle(.keyUp(.space), in: LayerGeometry(rect: .zero))
        #expect(!model.isOn)
    }

    @Test func aSliderSetsTheNearestStep() {
        let context = context(.slider), knob = context.layoutStyle()[SliderStyle.self].knobDiameter
        let slider = SliderLayer(context, context.binding(\.level), in: 0...10, step: 1)
        let rect = Rect(x: 0, y: 0, width: 100 + knob, height: 20)  // the knob moves 100 points
        press(slider, x: knob / 2 + 32, in: rect)
        #expect(model.level == 3)
        _ = slider.handle(.keyDown(.arrowRight), in: LayerGeometry(rect: rect))
        #expect(model.level == 4)
        press(slider, x: 1000, in: rect)
        #expect(model.level == 10)
        _ = slider.handle(.keyDown(.arrowRight), in: LayerGeometry(rect: rect))
        #expect(model.level == 10)
    }

    @Test func aChoiceSetsTheValueOfAnOption() {
        let context = context(.choice)
        let choice = ChoiceLayer(context, [10, 20, 30], selection: context.binding(\.size))
        let rect = Rect(x: 0, y: 0, width: 90, height: 20)
        choice.placed(size: rect.size, children: (0..<3).map { Rect(x: Double($0) * 30, y: 0, width: 30, height: 20) })
        press(choice, x: 75, in: rect)
        #expect(model.size == 30)
        #expect((0..<3).map { choice.states(ofChild: $0).contains(.selected) } == [false, false, true])
        for (key, size) in [(Key.arrowRight, 30), (.arrowLeft, 20), (.arrowLeft, 10), (.arrowLeft, 10)] {
            #expect(choice.handle(.keyDown(key)))
            #expect(model.size == size)
        }
    }

    // MARK: Text fields

    /// A field that has just been given the keyboard.
    private func field() -> TextFieldLayer<FormModel> {
        let context = context(.textField)
        let field = TextFieldLayer(context, context.binding(\.name), placeholder: "") { $0.submitted += 1 }
        field.placed(size: Size(width: 200, height: 30), children: [])
        field.tookKeyboard()
        _ = field.handle(.focusGained)
        return field
    }

    /// Where the gap before character `i` is.
    private func x(_ i: Int) -> Double {
        let style = context(.textField).layoutStyle()
        return style.padding.left + style.text.font.width(of: String(model.name.prefix(i)), size: style.text.size)
    }

    private func drag(_ field: TextFieldLayer<FormModel>, _ from: Double, _ to: Double) {
        _ = field.handle(.pointerDown(PointerEvent(x: from, y: 10, button: .primary)))
        _ = field.handle(.pointerMove(PointerEvent(x: to, y: 10, button: .primary)))
        _ = field.handle(.pointerUp(PointerEvent(x: to, y: 10, button: .primary)))
    }

    /// The selected text, found by copying it. Nil if nothing is selected.
    private func selected(_ field: TextFieldLayer<FormModel>, _ command: EditCommand = .copy) -> String? {
        var copied: String?
        let previous = Clipboard.writer
        Clipboard.writer = { copied = $0 }
        defer { Clipboard.writer = previous }
        #expect(field.handle(.edit(command)))
        return copied
    }

    @Test func theFirstClickSelectsAllAndTheNextPlacesTheCaret() {
        let field = field()
        drag(field, x(2), x(2) + 2)  // a little shaky
        #expect(selected(field) == "Hello")
        drag(field, x(5) + 30, x(5) + 30)  // too far away for a double-click
        #expect(selected(field) == nil)
        _ = field.handle(.text("!"))
        #expect(model.name == "Hello!")
    }

    @Test func aDoubleClickSelectsAll() {
        let field = field()
        _ = field.handle(.keyDown(.home))
        drag(field, x(2), x(2))
        #expect(selected(field) == nil)
        drag(field, x(2), x(2))
        #expect(selected(field) == "Hello")
    }

    @Test func draggingAndShiftClickingSelectARange() {
        let field = field()
        drag(field, x(1), x(4))  // even in the press that gives it the keyboard
        #expect(selected(field) == "ell")
        drag(field, x(3), -50)  // backwards, past the edge
        #expect(selected(field) == "Hel")
        _ = field.handle(.keyDown(.end))
        _ = field.handle(.keyDown(.shiftLeft))
        drag(field, x(2), x(2))
        _ = field.handle(.keyUp(.shiftLeft))
        #expect(selected(field) == "llo")
    }

    @Test func cutCopyAndPaste() {
        let field = field()
        drag(field, x(1), x(3))
        #expect(selected(field, .cut) == "el")
        #expect(model.name == "Hlo")
        #expect(selected(field, .cut) == nil)  // nothing is selected: the clipboard stays as it is
        #expect(model.name == "Hlo")
        _ = field.handle(.edit(.paste("one\r\ntwo")))
        #expect(model.name == "Hone twolo")
    }

    @Test func leavingTheWindowKeepsTheSelection() {
        let field = field()
        drag(field, x(1), x(3))
        _ = field.handle(.focusLost)
        _ = field.handle(.focusGained)
        #expect(selected(field) == "el")
    }

    @Test func enterRunsTheAction() {
        let field = field()
        #expect(field.handle(.keyDown(.enter)))
        #expect(model.submitted == 1)
        #expect(field.handle(.keyDown(.numpadEnter)))
        #expect(model.submitted == 2)
        #expect(!field.handle(.keyDown(.escape)))  // for the modal it is in
    }

    @Test func textThatTheAppShortened() {
        let field = field()
        drag(field, x(2), x(5))
        model.name = "Hi"
        _ = field.handle(.text("!"))
        #expect(model.name == "Hi!")
    }

    @Test func aFieldTakesTextWhileItHasTheKeyboard() {
        let field = field(), geometry = LayerGeometry(rect: Rect(x: 5, y: 6, width: 200, height: 30))
        #expect(field.textInputArea(in: geometry) == geometry.rect)
        _ = field.handle(.focusLost)
        #expect(field.textInputArea(in: geometry) == nil)
    }
}
