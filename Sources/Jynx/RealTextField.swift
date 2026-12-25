import Jynx2D
import JynxCore

/// A text field in a layer, for the platform to put one of its own over.
///
/// A phone offers its editing tools (the menu with Copy and Paste, the handles on a selection, the
/// magnifier) only for its own text fields. So there, an invisible one lies over each field that an app
/// draws. It takes the touches and does the editing, and shows its caret and selection. The app
/// draws the text, which has to be in the same place: same font, size and padding, middle of the height.
public struct RealTextField {
    /// The same for as long as it is the same field.
    public var id: ObjectIdentifier
    /// The field, with its padding, in app pixels.
    public var area: Rect
    /// The part of `area` that can be seen.
    public var visible: Rect
    public var font: Font
    /// Of the text, in app pixels.
    public var size: Double
    /// Beside the text, in app pixels.
    public var padding: (left: Double, right: Double)
    public var text: String
    public var caretColor: Color
    /// Whether the field has the app's keyboard.
    public var isFocused = false
    /// Call when the user starts editing: gives it the app's keyboard.
    public var focus: @MainActor () -> Void = {}
    /// Call when the user has changed the text.
    public var edit: @MainActor (String) -> Void
    /// Call with how far the text is scrolled to the left, in app pixels.
    public var scroll: @MainActor (Double) -> Void

    public init(id: ObjectIdentifier, area: Rect, visible: Rect, font: Font, size: Double, padding: (left: Double, right: Double),
                text: String, caretColor: Color, edit: @escaping @MainActor (String) -> Void, scroll: @escaping @MainActor (Double) -> Void) {
        self.id = id
        self.area = area
        self.visible = visible
        self.font = font
        self.size = size
        self.padding = padding
        self.text = text
        self.caretColor = caretColor
        self.edit = edit
        self.scroll = scroll
    }
}
