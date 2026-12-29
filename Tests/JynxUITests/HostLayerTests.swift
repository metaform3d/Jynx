import Jynx
@testable import JynxUI
import Testing

@MainActor
final class RecordingLayer: PlaceableLayer {
    var placement: any LayerPlacement = FillPlacement()
    var log: [String] = []
    var acceptsFocus: Bool { true }
    var drawing: DrawStrategy { .nothing }
    func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown: log.append("down")
        case .pointerUp: log.append("up")
        case .keyDown: log.append("key")
        case .pointerExit: log.append("exit")
        default: break
        }
        return true
    }
}

@MainActor
@Suite struct HostLayerTests {
    let geometry = LayerGeometry(rect: Rect(x: 0, y: 0, width: 20, height: 20))
    let press = PointerEvent(x: 10, y: 10, button: .primary)

    @Test func disabledLayersGetNoPressesOrKeys() {
        let layer = RecordingLayer()
        let host = HostLayer(layer, modelID: { ObjectIdentifier(layer) }, isEnabled: { false }, focus: KeyboardFocus())
        host.show(true)
        #expect(host.handle(.pointerDown(press), in: geometry))  // used up, not passed to what's behind
        _ = host.handle(.pointerUp(press), in: geometry)
        #expect(!host.handle(.keyDown(.space), in: geometry))
        #expect(layer.log.isEmpty)
        #expect(!host.canTakeFocus)
    }

    @Test func aPressBegunWhileEnabledFinishes() {
        let model = TestModel()
        model.count = 1
        let layer = RecordingLayer()
        let host = HostLayer(layer, modelID: { ObjectIdentifier(layer) }, isEnabled: { model.hasCount }, focus: KeyboardFocus())
        host.show(true)
        _ = host.handle(.pointerDown(press), in: geometry)
        model.count = 0
        _ = host.handle(.pointerUp(press), in: geometry)
        #expect(layer.log == ["down", "up"])
    }

    @Test func filesCanBeDroppedOnlyOnEnabledLayers() {
        let model = TestModel()
        let layer = DropLayer()
        let host = HostLayer(layer, modelID: { ObjectIdentifier(layer) }, isEnabled: { model.hasCount }, focus: KeyboardFocus())
        let drag = FileDrag(x: 10, y: 10)
        model.count = 1
        #expect(host.fileDropSite(for: drag, in: geometry) == nil)  // not shown
        host.show(true)
        #expect(host.fileDropSite(for: drag, in: geometry) != nil)
        model.count = 0
        #expect(host.fileDropSite(for: drag, in: geometry) == nil)
    }

    @Test func aPressCanBeCancelled() {
        let layer = RecordingLayer()
        let host = HostLayer(layer, modelID: { ObjectIdentifier(layer) }, isEnabled: { true }, focus: KeyboardFocus())
        host.show(true)
        host.cancelPress()
        #expect(layer.log.isEmpty)
        _ = host.handle(.pointerDown(press), in: geometry)
        host.cancelPress()
        _ = host.handle(.pointerUp(press), in: geometry)
        #expect(layer.log == ["down", "exit"])
    }

    @Test func hiddenLayersLetThePointerThrough() {
        let layer = RecordingLayer()
        let host = HostLayer(layer, modelID: { ObjectIdentifier(layer) }, isEnabled: { true }, focus: KeyboardFocus())
        #expect(!host.hitTest(x: 10, y: 10, in: geometry))  // not laid out yet
        host.show(true)
        #expect(host.hitTest(x: 10, y: 10, in: geometry))
        host.show(false)
        #expect(!host.hitTest(x: 10, y: 10, in: geometry))
        #expect(!host.canTakeFocus)
    }

    @Test func changingModelsCancelsAPress() {
        let first = TestModel(), second = TestModel()
        let current = Current(first)
        let layer = RecordingLayer()
        let host = HostLayer(layer, modelID: { ObjectIdentifier(current.model) }, isEnabled: { true }, focus: KeyboardFocus())
        host.show(true)
        _ = host.handle(.pointerDown(press), in: geometry)
        current.model = second
        _ = host.handle(.pointerUp(press), in: geometry)
        #expect(layer.log == ["down", "exit"])
        _ = host.handle(.pointerDown(press), in: geometry)
        _ = host.handle(.pointerUp(press), in: geometry)
        #expect(layer.log == ["down", "exit", "down", "up"])  // the next press is an ordinary one
    }

    @Test func hidingCancelsAPress() {
        let layer = RecordingLayer()
        let host = HostLayer(layer, modelID: { ObjectIdentifier(layer) }, isEnabled: { true }, focus: KeyboardFocus())
        host.show(true)
        _ = host.handle(.pointerDown(press), in: geometry)
        host.show(false)
        _ = host.handle(.pointerUp(press), in: geometry)
        #expect(layer.log == ["down", "exit"])
    }
}

@MainActor
final class Current {
    var model: TestModel
    init(_ model: TestModel) { self.model = model }
}

@MainActor
private final class DropLayer: PlaceableLayer, FileDropTarget {
    var placement: any LayerPlacement = FillPlacement()
    var drawing: DrawStrategy { .nothing }
    var droppableFiles: [FileType] { [.any] }
    func filesDropped(_ files: [DroppedFile], at drag: FileDrag) {}
}
