import Jynx

/// A whole UI as one layer: its elements' layers, and the keyboard among them.
@MainActor
final class LayoutLayer: Layer {
    private let group: GroupLayer
    private let focus: KeyboardFocus

    init(_ app: AppContext, _ layers: [any Layer], focus: KeyboardFocus) {
        group = GroupLayer(context: app, root: ClearLayer(), sublayers: layers)
        self.focus = focus
    }

    var acceptsFocus: Bool { focus.hasControls }

    func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        switch event {
        case .keyDown, .keyUp, .text, .edit, .focusGained, .focusLost: focus.handle(event)
        default: group.handle(event, in: geometry)
        }
    }

    func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool { group.hitTest(x: x, y: y, in: geometry) }
    func update(_ time: FrameTime) { group.update(time) }
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) { group.draw(frame, in: geometry) }
    func textInputArea(in geometry: LayerGeometry) -> Rect? { focus.current?.currentTextInputArea }
}

/// Covers the app's area for other layers to be placed in. The pointer goes through it.
@MainActor
private final class ClearLayer: Layer {
    func hitTest(x: Double, y: Double) -> Bool { false }
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {}
}
