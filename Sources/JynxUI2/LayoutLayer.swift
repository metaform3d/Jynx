import Jynx

/// A whole UI as one layer: its elements' layers, and the keyboard among them.
@MainActor
final class LayoutLayer: Layer {
    private let app: AppContext
    private let group: GroupLayer
    private let focus: KeyboardFocus
    private let touch: TouchScrolling

    init(_ app: AppContext, _ layers: [any Layer], focus: KeyboardFocus) {
        self.app = app
        group = GroupLayer(context: app, root: ClearLayer(), sublayers: layers)
        self.focus = focus
        touch = TouchScrolling(app.frames)
        touch.isDragUsed = { focus.findControls().contains(where: \.isUsingDrag) }
        touch.cancelPress = { for host in focus.findControls() { host.cancelPress() } }
    }

    var acceptsFocus: Bool { focus.hasControls || touch.isDragUsed() }  // during a drag, for Escape

    func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        switch event {
        case .keyDown, .keyUp, .text, .edit, .focusGained, .focusLost: focus.handle(event)
        default:
            touch.takes(event, at: .now, pixelsPerPoint: app.displayScale) { [group] in group.handle(.scroll($0), in: geometry) }
                || group.handle(event, in: geometry)
        }
    }

    func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool { group.hitTest(x: x, y: y, in: geometry) }
    func update(_ time: FrameTime) {
        touch.update(time.delta)
        group.update(time)
    }
    var drawing: DrawStrategy { group.drawing }
    func textInputArea(in geometry: LayerGeometry) -> Rect? { focus.current?.currentTextInputArea }
    func endTextInput() { focus.endTextInput() }
    func textFields(in geometry: LayerGeometry) -> [RealTextField] {
        focus.findControls().filter(\.layer.isTextInput).flatMap { [focus] host in
            host.currentTextFields.map { field in
                var field = field
                field.isFocused = focus.current === host
                field.focus = { focus.move(to: host) }
                return field
            }
        }
    }
}

/// Covers the app's area for other layers to be placed in. The pointer goes through it.
@MainActor
private final class ClearLayer: Layer {
    func hitTest(x: Double, y: Double) -> Bool { false }
    var drawing: DrawStrategy { .nothing }
}
