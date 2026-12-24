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
    /// The colours to draw with now, for what a style doesn't cover.
    public var theme: @MainActor () -> Theme { { [sheet] in sheet().theme } }

    let sheet: @MainActor () -> StyleSheet
    /// The element's style without its states, as of the last layout.
    let layoutStyle: @MainActor () -> Style
    /// The states of the elements around it.
    let outerStates: @MainActor () -> [StyleTag]

    /// The element's style now: from its tags, the states of the elements around it, and
    /// `states`, the layer's own. For drawing: read there, a change redraws the layer.
    /// `textColor` is one from the layout, which goes before the tags' but not the states'.
    public func style(_ states: [StyleTag] = [], textColor: Color? = nil) -> Style {
        var style = layoutStyle()
        if let textColor { style.text.color = textColor }
        return sheet().style(style, in: outerStates() + states + (isEnabled() ? [] : [.disabled]))
    }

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
