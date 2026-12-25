/// The keyboard that a phone or tablet shows on its screen while an app takes text.
@MainActor
public enum OnScreenKeyboard {
    /// Whether typing is likely to need one: the main way to point is a finger. It covers part of
    /// the app, and a browser shows it only in response to a tap, so an app shouldn't start by
    /// taking text. Set by whatever runs the app.
    public static var isLikely = false
}
