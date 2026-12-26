import Jynx
import Observation

/// What an element's layer is made with: the app, access to the model, and how it should look.
@MainActor
public struct LayerContext<Model: AnyObject & Observable> {
    public var app: AppContext { findApp() }
    let findApp: @MainActor () -> AppContext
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
    /// The element's style without its states, as of the last layout. For sizes.
    public let layoutStyle: @MainActor () -> Style
    /// What it is scrolled by, if anything.
    let scroll: ScrollState?
    /// Where the last layout put it, in the same coordinates as `scroll.area`.
    let place: @MainActor () -> Rect
    /// The states of the elements around it.
    let outerStates: @MainActor () -> [StyleTag]

    /// The element's style now: from its tags, the states of the elements around it, and
    /// `states`, the layer's own. For drawing: read there, a change redraws the layer.
    public func style(_ states: [StyleTag] = []) -> Style {
        let all = outerStates() + states
        return sheet().style(layoutStyle(), in: isEnabled() ? all : all.filter { $0 != .hovered } + [.disabled])
    }

    /// What a look draws with, for a layer in these states.
    public func state(_ states: [StyleTag] = []) -> ControlState {
        ControlState(isPressed: states.contains(.pressed), isHovered: states.contains(.hovered) && isEnabled(),
                     isEnabled: isEnabled(), style: style(states))
    }

    /// Reads a value from the model, each time it is called.
    public func value<Value>(_ path: KeyPath<Model, Value>) -> @MainActor () -> Value {
        { [findModel] in findModel()[keyPath: path] }
    }

    public func binding<Value>(_ path: ReferenceWritableKeyPath<Model, Value>) -> Binding<Value> {
        Binding(get: { [findModel] in findModel()[keyPath: path] }, set: { [findModel] in findModel()[keyPath: path] = $0 })
    }
}
