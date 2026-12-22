/// The system clipboard. To copy, call `write`. Pasting comes as an event with the text,
/// `InputEvent.edit(.paste(text))`: a browser only lets a page read the clipboard when the
/// user pastes.
@MainActor
public enum Clipboard {
    /// How to reach the system's clipboard: set by whatever runs the app.
    public static var writer: (@MainActor (String) -> Void)?

    /// Puts `text` on the clipboard. Browsers allow this only in response to input: call it
    /// while handling an event.
    public static func write(_ text: String) {
        writer?(text)
    }
}
