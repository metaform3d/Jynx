import Observation

/// The keyboard that a phone or tablet shows on its screen while an app takes text.
@MainActor
public enum OnScreenKeyboard {
    /// Whether typing is likely to need one: the main way to point is a finger. It covers part of
    /// the app, and a browser shows it only in response to a tap, so an app shouldn't start by
    /// taking text. Set by whatever runs the app. The developer menu can change it while the app
    /// runs, so it is observable, like a model's values.
    public static var isLikely: Bool {
        get { state.isLikely }
        set { if newValue != state.isLikely { state.isLikely = newValue } }
    }

    private static let state = State()

    @Observable @MainActor
    final class State {
        var isLikely = false
    }
}
