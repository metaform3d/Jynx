import Jynx
import Observation

/// Stands in the app's layers for an element's layer, and applies what the layout knows about
/// the element, so that no control has to:
/// - Hidden, it draws nothing and the pointer goes through it.
/// - Disabled, nothing new can be started in it: presses, scrolling, keys and text don't reach
///   the layer. A press that began while it was enabled can finish.
/// - If it is hidden or its model becomes a different object during a press, the press is
///   cancelled: the layer gets `pointerExit`, and no release.
/// - If a finger starts to scroll what the element is in, its press is cancelled the same way.
/// - It gets keyboard events only while it has the keyboard, from the UI's `KeyboardFocus`.
@Observable @MainActor
final class HostLayer: Layer {
    /// Set by each layout. False until the first, when the layer has no place yet.
    private(set) var isShown = false
    @ObservationIgnored let layer: any PlaceableLayer
    @ObservationIgnored private let isEnabled: @MainActor () -> Bool
    @ObservationIgnored private let modelID: @MainActor () -> ObjectIdentifier
    @ObservationIgnored private let focus: KeyboardFocus
    /// Whether it may have the keyboard when the UI is first shown.
    @ObservationIgnored let startsFocused: Bool
    /// Where it was last drawn.
    @ObservationIgnored private var geometry = LayerGeometry(rect: .zero)
    /// Buttons whose press reached the layer, so their release has to as well.
    @ObservationIgnored private var pressed: Set<PointerButton> = []
    /// The model when the press began.
    @ObservationIgnored private var pressedModel: ObjectIdentifier?

    init(_ layer: any PlaceableLayer, modelID: @escaping @MainActor () -> ObjectIdentifier, isEnabled: @escaping @MainActor () -> Bool,
         focus: KeyboardFocus, startsFocused: Bool = false) {
        self.layer = layer
        self.modelID = modelID
        self.isEnabled = isEnabled
        self.focus = focus
        self.startsFocused = startsFocused
    }

    func show(_ shown: Bool) {
        if shown != isShown { isShown = shown }
    }

    func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool {
        if !pressed.isEmpty, !isShown || modelID() != pressedModel {
            pressed = []
            _ = layer.handle(.pointerExit, in: geometry)
        }
        switch event {
        case .pointerDown(let p):
            guard isEnabled() else { return true }  // used up: it mustn't reach what's behind
            if pressed.isEmpty { pressedModel = modelID() }
            pressed.insert(p.button)
            focus.pressed(on: self)
        case .pointerUp(let p):
            guard pressed.remove(p.button) != nil else { return true }
        case .scroll, .keyDown, .text, .edit:
            guard isEnabled() else { return false }
        default:
            break
        }
        return layer.handle(event, in: geometry)
    }

    /// Whether the layer does something with the drag of a press it has now.
    var isUsingDrag: Bool { !pressed.isEmpty && layer.usesDrags }

    /// Cancels the press the layer has, if any: a finger is scrolling instead.
    func cancelPress() {
        guard !pressed.isEmpty else { return }
        pressed = []
        _ = layer.handle(.pointerExit, in: geometry)
    }

    func hitTest(x: Double, y: Double, in geometry: LayerGeometry) -> Bool {
        isShown && layer.hitTest(x: x, y: y, in: geometry)
    }

    var drawing: DrawStrategy {
        .parts { [self] geometry in
            guard isShown else { return [] }
            self.geometry = geometry
            var parts = [DrawPart(layer.drawing, in: geometry)]
            if focus.ringed == ObjectIdentifier(self) { parts.append(DrawPart(.shared(focus.drawRing), in: geometry)) }
            return parts
        }
    }

    // The keyboard. The app's layers don't pass it on to this one (`acceptsFocus` is false):
    // `KeyboardFocus` does.

    var canTakeFocus: Bool { isShown && isEnabled() && layer.acceptsFocus }
    func sendKeyboard(_ event: InputEvent) -> Bool { handle(event, in: geometry) }
    func handle(_ key: Key, fromChild index: Int) -> Bool {
        isShown && isEnabled() && layer.handle(key, fromChild: index)
    }
    var currentTextInputArea: Rect? { isShown ? layer.textInputArea(in: geometry) : nil }

    var currentTextFields: [RealTextField] { canTakeFocus ? layer.textFields(in: geometry) : [] }

    // The rest is the layer's own.
    var placement: any LayerPlacement { layer.placement }
    var zIndex: Double { layer.zIndex }
    var clipsToRect: Bool { layer.clipsToRect }
    func update(_ time: FrameTime) { layer.update(time) }
}

extension HostLayer: FileDropRelay {
    func fileDropSite(for drag: FileDrag, in geometry: LayerGeometry) -> FileDropSite? {
        isShown && isEnabled() ? FileDropSite.find(in: layer, for: drag, geometry) : nil
    }
}
