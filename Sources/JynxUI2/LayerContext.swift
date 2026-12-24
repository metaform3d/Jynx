import Jynx
import Observation

/// What an element's layer is made with: the app, access to the model, and how it should look.
@MainActor
public struct LayerContext<Model: AnyObject & Observable> {
    public let app: AppContext
    let findModel: @MainActor () -> Model
    /// The element's model now. It can become a different object while the layer lives, so
    /// read it here when needed, or use `value` and `binding`; don't keep it.
    public var model: Model { findModel() }
    /// Whether the element and all those around it are enabled now (see `UIElement.enable`).
    /// For drawing: read there, a change redraws the layer. Input needs no check, since a
    /// disabled layer doesn't get any.
    public let isEnabled: @MainActor () -> Bool
    /// The colours to draw with now.
    public let theme: @MainActor () -> Theme

    /// The element's style now, worked out from its tags. For drawing: read there, a change
    /// redraws the layer.
    public let style: @MainActor () -> Style

    /// The state for a look to draw.
    public func state(isPressed: Bool = false, isHovered: Bool = false) -> ControlState {
        let isEnabled = isEnabled()
        return ControlState(isPressed: isPressed, isHovered: isHovered && isEnabled, isEnabled: isEnabled, theme: theme())
    }

    public func state(_ click: ClickTracker) -> ControlState {
        state(isPressed: click.isPressed, isHovered: click.isHovered)
    }

    /// Reads a value from the model, each time it is called.
    public func value<Value>(_ path: KeyPath<Model, Value>) -> @MainActor () -> Value {
        { [findModel] in findModel()[keyPath: path] }
    }

    public func binding<Value>(_ path: ReferenceWritableKeyPath<Model, Value>) -> Binding<Value> {
        Binding(get: { [findModel] in findModel()[keyPath: path] }, set: { [findModel] in findModel()[keyPath: path] = $0 })
    }
}
