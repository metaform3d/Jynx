import Jynx
import Observation

/// A layer that a layout can place.
@MainActor
public protocol PlaceableLayer: Layer {
    /// Set by the layout. The layer's coordinates are points from its top-left corner.
    var placement: any LayerPlacement { get set }
    /// Called after each layout with the layer's exact size, and where its element's children
    /// are (those shown), in the layer's coordinates. A control that arranges parts with a layout (labels on
    /// buttons, say) draws its own graphics to match. The default does nothing.
    func placed(size: Size, children: [Rect])
    /// Whether it is for editing text. Then it shows by itself that it has the keyboard, instead of
    /// getting a ring. (Whether a layer can have the keyboard at all is `acceptsFocus`.) The default is false.
    var isTextInput: Bool { get }
    /// Whether a click gives it the keyboard. Then a click on something else that has no use for the
    /// keyboard doesn't take it away. The default is `isTextInput`.
    var takesKeyboardWhenClicked: Bool { get }
    /// It was given the keyboard, by a click, Tab or the layout. `focusGained` follows, now or when
    /// the window has the focus. That also comes, without this, each time the user returns to the
    /// window. The default does nothing.
    func tookKeyboard()
    /// A key that the control with the keyboard had no use for. The control is in the element's
    /// child at `index`. Returns false if this has no use for it either. The default does that.
    func handle(_ key: Key, fromChild index: Int) -> Bool
    /// Whether it does something with the drag of the press it has now, as a slider does. If not,
    /// a finger that moves up or down scrolls what the layer is in, and the press is cancelled:
    /// the layer gets `pointerExit`, and no release. The default is false.
    var usesDrags: Bool { get }
    /// A layer that draws over the elements inside this one's, which are over this one. It is placed
    /// like it, and gets no input. Asked for once. The default is nil.
    var overlay: OverlayLayer? { get }
    /// The states it is in now, such as `.pressed`, in the order they apply. The elements inside
    /// it get them too. The default is none. (`.disabled` is added by the layout.)
    var states: [StyleTag] { get }
    /// More states, for only one of its element's children: a control with several parts, such as
    /// a choice. The default is none.
    func states(ofChild index: Int) -> [StyleTag]
}

extension PlaceableLayer {
    public var isTextInput: Bool { false }
    public var takesKeyboardWhenClicked: Bool { isTextInput }
    public func tookKeyboard() {}
    public func handle(_ key: Key, fromChild index: Int) -> Bool { false }
    public var usesDrags: Bool { false }
    public var overlay: OverlayLayer? { nil }
    public var states: [StyleTag] { [] }
    public func states(ofChild index: Int) -> [StyleTag] { [] }
    public func placed(size: Size, children: [Rect]) {}
}

/// What a `PlaceableLayer` draws over the elements inside its own.
@Observable @MainActor
public final class OverlayLayer: Layer, CachedDrawing, LayerPlacement {
    public let cache = DrawCache()
    /// The layer it belongs to.
    @ObservationIgnored weak var owner: (any PlaceableLayer)?
    private let content: @MainActor (SharedDrawContext) -> Void

    public init(_ draw: @escaping @MainActor (SharedDrawContext) -> Void) { content = draw }

    /// All of the owner's area, in the same coordinates.
    public var placement: any LayerPlacement { self }
    public func place(in parent: Rect) -> LayerGeometry {
        LayerGeometry(rect: parent, origin: .topLeft, scale: owner?.placement.place(in: parent).scale ?? 1)
    }
    public var zIndex: Double { 1 }
    public func hitTest(x: Double, y: Double) -> Bool { false }
    public func draw(_ target: SharedDrawContext) { content(target) }
}
