import Observation

/// Whether a key is being held down, from `AppContext.keyState(_:)`. Read `isDown` in `update`
/// to act for as long as it is held. It is `@Observable`: something drawn from it is drawn
/// again when it changes, also `.onDemand`.
///
/// It follows the key for as long as the app keeps this object.
@Observable @MainActor
public final class KeyState {
    @ObservationIgnored public let keys: Set<Key>
    /// Whether any of `keys` is held.
    public private(set) var isDown = false

    init(_ keys: Set<Key>) { self.keys = keys }
}

/// Which of an app's controls are being held down, as an `OptionSet` the app defines, from
/// `AppContext.keyOptions(_:)`. `@Observable`, like `KeyState`, and it also follows its keys
/// for as long as the app keeps this object.
@Observable @MainActor
public final class KeyOptions<Options: OptionSet & Equatable> {
    @ObservationIgnored public let map: [Key: Options]
    /// The options of all the keys held now.
    public private(set) var current: Options = []

    init(_ map: [Key: Options]) { self.map = map }
}

/// Told by a `LayerStack` which keys its base holds.
@MainActor
protocol KeyWatcher: AnyObject {
    func watches(_ key: Key) -> Bool
    func update(held: Set<Key>)
}

extension KeyState: KeyWatcher {
    func watches(_ key: Key) -> Bool { keys.contains(key) }

    func update(held: Set<Key>) {
        let isDown = !keys.isDisjoint(with: held)
        if isDown != self.isDown { self.isDown = isDown }
    }
}

extension KeyOptions: KeyWatcher {
    func watches(_ key: Key) -> Bool { map[key] != nil }

    func update(held: Set<Key>) {
        var options: Options = []
        for key in held { if let option = map[key] { options.formUnion(option) } }
        if options != current { current = options }
    }
}

extension AppContext {
    /// Follows whether a key is held, or any of several (both Shift keys, for example):
    ///
    ///     let laser = context.keyState(.space)  // in init; then in update: if laser.isDown { ... }
    ///
    /// The app counts as using the key, so its `handle` needn't, though it still gets the events.
    /// As with events, keys used by a layer above (typing in a text field) don't count, and
    /// nothing is held while a modal layer is shown or the app doesn't have keyboard focus.
    ///
    /// A tap can begin and end between two frames: for something done once per press, use `keyDown`
    /// with `isRepeat: false`.
    public func keyState(_ keys: Key...) -> KeyState {
        let state = KeyState(Set(keys))
        router.watchKeys(state)
        return state
    }

    /// Follows several keys as one `OptionSet`. More than one key can have the same option:
    ///
    ///     let controls = context.keyOptions([.arrowLeft: Controls.left, .letter("A"): .left, .space: .fire])
    ///     // then in update: if controls.current.contains(.left) { ... }
    ///
    /// Otherwise like `keyState(_:)`.
    public func keyOptions<Options: OptionSet & Equatable>(_ map: [Key: Options]) -> KeyOptions<Options> {
        let options = KeyOptions(map)
        router.watchKeys(options)
        return options
    }
}
