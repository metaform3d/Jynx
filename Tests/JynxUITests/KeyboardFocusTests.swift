import Jynx
@testable import JynxUI
import Testing

@MainActor
final class FocusLayer: PlaceableLayer {
    var placement: any LayerPlacement = FillPlacement()
    var acceptsFocus = true
    var isTextInput = false
    var isApp = false
    var takesKeyboardWhenClicked: Bool { isTextInput || isApp }
    var log: [String] = []
    var drawing: DrawStrategy { .nothing }
    var timesTaken = 0
    var usesDrags = false
    func tookKeyboard() { timesTaken += 1 }
    func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .focusGained: log.append("gained")
        case .focusLost: log.append("lost")
        case .keyDown(.space, _): log.append("space"); return true
        case .pointerDown: return true
        case .pointerExit: log.append("exit")
        default: break
        }
        return false
    }
}

@MainActor
@Suite struct KeyboardFocusTests {
    let focus = KeyboardFocus()
    let model = TestModel()
    let layers: [FocusLayer]
    let hosts: [HostLayer]

    /// Four controls. The second is disabled until the model has a count, and the last starts focused.
    init() {
        let layers = (0..<4).map { _ in FocusLayer() }
        var hosts: [HostLayer] = []
        for i in 0..<4 {
            let model = model
            let host = HostLayer(layers[i], modelID: { ObjectIdentifier(model) }, isEnabled: { i != 1 || model.hasCount },
                                 focus: focus, startsFocused: i == 3)
            host.show(true)
            hosts.append(host)
        }
        self.layers = layers
        self.hosts = hosts
        focus.findControls = { hosts }
        _ = focus.handle(.focusGained)
    }

    private var current: Int? { hosts.firstIndex { $0 === focus.current } }

    @Test func tabGoesThroughWhatIsShownAndEnabled() {
        var order: [Int?] = []
        for _ in 0..<4 { _ = focus.handle(.keyDown(.tab)); order.append(current) }
        #expect(order == [0, 2, 3, 0])
        hosts[2].show(false)
        model.count = 1
        _ = focus.handle(.keyDown(.tab))
        #expect(current == 1)
        _ = focus.handle(.keyDown(.tab))
        #expect(current == 3)
        _ = focus.handle(.keyDown(.shiftLeft))
        _ = focus.handle(.keyDown(.tab))
        #expect(current == 1)
    }

    @Test func closingTheOnScreenKeyboardEndsTyping() {
        layers[0].isTextInput = true
        focus.pressed(on: hosts[0])
        focus.endTextInput()
        #expect(current == nil)
        focus.pressed(on: hosts[2])  // and nothing gives it back
        #expect(current == nil)
        _ = focus.handle(.keyDown(.tab))
        _ = focus.handle(.keyDown(.tab))
        #expect(current == 2)
        focus.endTextInput()
        #expect(current == 2)  // it wasn't typing
    }

    @Test func onlyTheCurrentControlGetsKeys() {
        #expect(!focus.handle(.keyDown(.space)))  // nothing has the keyboard
        _ = focus.handle(.keyDown(.tab))
        #expect(focus.handle(.keyDown(.space)))
        #expect(layers[0].log == ["gained", "space"])
        #expect(layers.dropFirst().allSatisfy { $0.log.isEmpty })
    }

    @Test func clicksGiveTheKeyboardOnlyToText() {
        let geometry = LayerGeometry(rect: Rect(x: 0, y: 0, width: 20, height: 20))
        let press = InputEvent.pointerDown(PointerEvent(x: 5, y: 5, button: .primary))
        layers[2].isTextInput = true
        _ = hosts[0].handle(press, in: geometry)
        #expect(current == nil)
        _ = hosts[2].handle(press, in: geometry)
        #expect(current == 2)
        #expect(focus.ringed == nil)  // text shows its own caret
        _ = hosts[0].handle(press, in: geometry)
        #expect(current == 2)  // typing can go on after clicking a button
        _ = focus.handle(.keyDown(.tab))
        #expect(focus.ringed == ObjectIdentifier(hosts[3]))
        _ = hosts[0].handle(press, in: geometry)
        #expect(current == nil)
    }

    @Test func startsWhereAskedAndAgainAfterAReset() {
        focus.layoutChanged()
        #expect(current == 3)
        _ = focus.handle(.keyDown(.tab))
        focus.layoutChanged()
        #expect(current == 0)  // only once
        focus.reset()
        #expect(current == nil)
        focus.layoutChanged()
        #expect(current == 3)
    }

    @Test func hidingAControlTakesTheKeyboardAway() {
        focus.layoutChanged()
        hosts[3].show(false)
        focus.layoutChanged()
        #expect(current == nil)
        #expect(layers[3].log == ["gained", "lost"])
    }

    @Test func escapeCancelsADrag() {
        let geometry = LayerGeometry(rect: Rect(x: 0, y: 0, width: 20, height: 20))
        _ = hosts[0].handle(.pointerDown(PointerEvent(x: 5, y: 5, button: .primary)), in: geometry)
        #expect(!focus.handle(.keyDown(.escape)))  // a press that isn't for dragging
        layers[0].usesDrags = true
        #expect(focus.handle(.keyDown(.escape)))
        #expect(layers[0].log == ["exit"])
        #expect(!focus.handle(.keyDown(.escape)))  // only once: the next is for a modal, say
    }

    @Test func leavingTheWindowTellsTheControl() {
        focus.layoutChanged()
        _ = focus.handle(.focusLost)
        #expect(focus.ringed == nil)
        _ = focus.handle(.focusGained)
        #expect(current == 3)
        #expect(layers[3].log == ["gained", "lost", "gained"])
        #expect(layers[3].timesTaken == 1)  // coming back isn't being given the keyboard
    }

    @Test func tabShowsWhatItReachesAndClicksDoNot() {
        var revealed: [Int?] = []
        let hosts = hosts
        focus.reveal = { host in revealed.append(hosts.firstIndex { $0 === host }) }
        _ = focus.handle(.keyDown(.tab))
        layers[2].isTextInput = true
        focus.pressed(on: hosts[2])
        #expect(revealed == [0])
    }

    @Test func unusedKeysAreOfferedAroundTheControl() {
        var offered: [Key] = []
        focus.passOn = { key, _ in offered.append(key); return key == .delete ? KeyUse() : nil }
        #expect(!focus.handle(.keyDown(.delete)))  // nothing has the keyboard
        _ = focus.handle(.keyDown(.tab))
        #expect(focus.handle(.keyDown(.delete)))
        #expect(focus.handle(.keyDown(.space)))  // the control's own
        #expect(focus.handle(.keyDown(.tab)))
        #expect(offered == [.delete, .tab])
        #expect(current == 2)
    }

    @Test func theSuccessorTakesOverOnlyFromARemovedControl() {
        let hosts = hosts
        focus.passOn = { _, _ in KeyUse(successor: hosts[2]) }
        focus.move(to: hosts[0])
        focus.layoutChanged()  // (gives it to the one that starts with it)
        focus.move(to: hosts[0])
        _ = focus.handle(.keyDown(.delete))
        focus.layoutChanged()
        #expect(current == 0)  // it is still there
        focus.layoutChanged()
        _ = focus.handle(.keyDown(.delete))
        focus.findControls = { Array(hosts.dropFirst()) }
        focus.layoutChanged()
        #expect(current == 2)
        #expect(focus.ringed == ObjectIdentifier(hosts[2]))
    }
}
