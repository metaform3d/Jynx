import Jynx
@testable import JynxUI
import Testing

/// Stands in for an app with a UI of its own.
@MainActor
private final class InnerUI: PlaceableLayer {
    var placement: any LayerPlacement = FillPlacement()
    let focus = KeyboardFocus()
    let controls = (0..<2).map { _ in FocusLayer() }
    let hosts: [HostLayer]

    init(model: TestModel) {
        let focus = focus
        let hosts = controls.map { HostLayer($0, modelID: { ObjectIdentifier(model) }, isEnabled: { true }, focus: focus, startsFocused: false) }
        self.hosts = hosts
        for host in hosts { host.show(true) }
        focus.isEmbedded = true
        focus.findControls = { hosts }
    }

    var acceptsFocus: Bool { true }
    var takesKeyboardWhenClicked: Bool { true }
    var drawing: DrawStrategy { .nothing }
    var current: Int? { hosts.firstIndex { $0 === focus.current } }
    func handle(_ event: InputEvent) -> Bool { focus.handle(event) }
}

/// An app between two controls of a UI.
@MainActor
@Suite struct AppFocusTests {
    private let focus = KeyboardFocus()
    private let app: InnerUI
    private let hosts: [HostLayer]

    init() {
        let model = TestModel(), focus = focus
        let app = InnerUI(model: model)
        let layers: [any PlaceableLayer] = [FocusLayer(), app, FocusLayer()]
        let hosts = layers.map { HostLayer($0, modelID: { ObjectIdentifier(model) }, isEnabled: { true }, focus: focus, startsFocused: false) }
        for host in hosts { host.show(true) }
        focus.findControls = { hosts }
        _ = focus.handle(.focusGained)
        self.app = app
        self.hosts = hosts
    }

    private var current: Int? { hosts.firstIndex { $0 === focus.current } }

    private func tab() -> [Int?] {
        #expect(focus.handle(.keyDown(.tab)))
        return [current, app.current]
    }

    @Test func tabGoesThroughTheAppAndOn() {
        #expect((0..<6).map { _ in tab() } == [[0, nil], [1, nil], [1, 0], [1, 1], [2, nil], [0, nil]])
    }

    @Test func shiftTabGoesBackOutOfTheApp() {
        focus.move(to: hosts[2])
        _ = focus.handle(.keyDown(.shiftLeft))
        #expect(tab() == [1, nil])
        // The app gets the keyboard while Shift is down, and only hears of Shift when it is pressed again.
        _ = focus.handle(.keyUp(.shiftLeft))
        _ = focus.handle(.keyDown(.shiftLeft))
        #expect((0..<3).map { _ in tab() } == [[1, 1], [1, 0], [0, nil]])
        _ = focus.handle(.keyUp(.shiftLeft))
        #expect((0..<2).map { _ in tab() } == [[1, nil], [1, 0]])  // forward again
    }

    @Test func aClickGivesTheAppTheKeyboardAndEscapeTakesIt() {
        focus.pressed(on: hosts[1])
        #expect(current == 1)
        focus.pressed(on: hosts[0])  // a button: the app keeps its keys
        #expect(current == 1)
        #expect(app.controls[0].log.isEmpty)
        #expect(focus.handle(.keyDown(.escape)))
        #expect(current == nil)
        #expect(!focus.handle(.keyDown(.escape)))
    }

    @Test func aTabThatLeavesAnAppIsNotUsedByIt() {
        _ = app.focus.handle(.focusGained)
        #expect(app.focus.handle(.keyDown(.tab)))
        #expect(app.focus.handle(.keyDown(.tab)))
        #expect(!app.focus.handle(.keyDown(.tab)))
        #expect(app.current == nil)
    }
}
