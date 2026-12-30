// Saved state: Codable values kept between runs, in files natively and localStorage in the browser.
import JynxCore
import Observation
#if os(Linux)
import Glibc
#elseif os(WASI)
import JavaScriptKit
#endif

/// Where saved state lives: text by key. `SavedState.store` is the app's own.
@MainActor
public protocol StateStore: AnyObject {
    func read(_ key: String) -> String?
    func write(_ text: String, for key: String) throws
    func remove(_ key: String)
}

public struct StateStoreError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// The app's state store, and saving what's pending before the app goes away.
@MainActor
public enum SavedState {
    /// Set from `AppConfig.id` before the app starts.
    public internal(set) static var appID = "jynx-app"

    /// Natively, a folder of `<key>.json` files: `$JYNX_STATE_DIR` if set, else
    /// `$XDG_DATA_HOME/<appID>`, else `~/.local/share/<appID>`. In the browser, localStorage
    /// keys `<appID>/<key>` (memory only if the page may not use localStorage).
    /// Replace it before creating any `Persistent` (with a `MemoryStateStore` in tests, say).
    public static var store: any StateStore {
        get {
            if let current { return current }
            let made = makeDefaultStore()
            current = made
            return made
        }
        set { current = newValue }
    }
    private static var current: (any StateStore)?

    /// Writes every `Persistent` with a change not yet saved. Runs when the app quits
    /// (natively) or the page is hidden (browser); call it yourself before anything risky.
    public static func saveAll() {
        let saves = pending
        pending = [:]
        for save in saves.values { save() }
    }

    static var pending: [ObjectIdentifier: @MainActor () -> Void] = [:]

    /// The `Persistent` values alive, by store and key: two with one key would overwrite each other.
    static var live: [LiveKey: WeakObject] = [:]

    struct LiveKey: Hashable {
        let store: ObjectIdentifier
        let key: String
    }

    struct WeakObject {
        weak var object: AnyObject?
    }

    private static func makeDefaultStore() -> any StateStore {
        #if os(Linux)
        func env(_ name: String) -> String? {
            guard let value = getenv(name) else { return nil }
            let text = String(cString: value)
            return text.isEmpty ? nil : text
        }
        let directory = env("JYNX_STATE_DIR")
            ?? env("XDG_DATA_HOME").map { "\($0)/\(appID)" }
            ?? "\(env("HOME") ?? ".")/.local/share/\(appID)"
        return FileStateStore(directory: directory)
        #elseif os(WASI)
        return LocalStorageStateStore(prefix: appID + "/") ?? MemoryStateStore()
        #else
        return MemoryStateStore()
        #endif
    }
}

/// Keeps state in memory only: for tests, or where nothing can be saved.
@MainActor
public final class MemoryStateStore: StateStore {
    public private(set) var values: [String: String] = [:]
    public init(_ values: [String: String] = [:]) { self.values = values }
    public func read(_ key: String) -> String? { values[key] }
    public func write(_ text: String, for key: String) throws { values[key] = text }
    public func remove(_ key: String) { values[key] = nil }
}

#if os(Linux)
/// One `<key>.json` file per key in `directory`, created when first written.
/// Writes go to a temporary file that then replaces the old one, so a crash can't leave half a file.
@MainActor
public final class FileStateStore: StateStore {
    public let directory: String

    public init(directory: String) { self.directory = directory }

    public func path(for key: String) -> String { "\(directory)/\(Self.fileName(key)).json" }

    public func read(_ key: String) -> String? {
        guard let file = fopen(path(for: key), "rb") else { return nil }
        defer { fclose(file) }
        var bytes: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = fread(&chunk, 1, chunk.count, file)
            if count > 0 { bytes.append(contentsOf: chunk[..<count]) }
            if count < chunk.count { break }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public func write(_ text: String, for key: String) throws {
        try makeDirectories()
        let target = path(for: key), temporary = target + ".tmp"
        guard let file = fopen(temporary, "wb") else { throw failure("can't create \(temporary)") }
        let bytes = Array(text.utf8)
        let written = bytes.withUnsafeBufferPointer { fwrite($0.baseAddress, 1, $0.count, file) }
        let closed = fclose(file) == 0
        guard written == bytes.count, closed else {
            unlink(temporary)
            throw failure("can't write \(temporary)")
        }
        guard rename(temporary, target) == 0 else { throw failure("can't replace \(target)") }
    }

    public func remove(_ key: String) {
        unlink(path(for: key))
    }

    private func makeDirectories() throws {
        var path = directory.hasPrefix("/") ? "" : "."
        for part in directory.split(separator: "/") {
            path += "/" + part
            if mkdir(path, 0o755) != 0 && errno != EEXIST { throw failure("can't create \(path)") }
        }
    }

    private func failure(_ message: String) -> StateStoreError {
        StateStoreError("\(message): \(String(cString: strerror(errno)))")
    }

    /// Letters, digits, '-', '_' and '.' as they are; other bytes as %XX (so "a/b" can't escape).
    static func fileName(_ key: String) -> String {
        var out = ""
        for byte in key.utf8 {
            let scalar = Unicode.Scalar(byte)
            if scalar.properties.isAlphabetic && byte < 0x80 || ("0"..."9").contains(scalar) || "-_.".unicodeScalars.contains(scalar),
               !(out.isEmpty && byte == UInt8(ascii: ".")) {
                out.unicodeScalars.append(scalar)
            } else {
                let hex = String(byte, radix: 16, uppercase: true)
                out += "%" + (hex.count == 1 ? "0" + hex : hex)
            }
        }
        return out.isEmpty ? "%" : out
    }
}
#endif

#if os(WASI)
/// The page's localStorage, with keys prefixed. Shared by every app served from the same origin,
/// hence the prefix.
@MainActor
public final class LocalStorageStateStore: StateStore {
    public let prefix: String
    private let storage: JSObject

    /// Nil when the page may not use localStorage (some private-browsing modes throw).
    public init?(prefix: String) {
        // Reading `window.localStorage` itself can throw, so read it through Reflect.get.
        guard let reflect = JSObject.global.Reflect.object,
              let value = try? reflect.throwing.get!(JSObject.global, "localStorage"),
              let storage = value.object
        else { return nil }
        self.prefix = prefix
        self.storage = storage
    }

    public func read(_ key: String) -> String? {
        (try? storage.throwing.getItem!(prefix + key))?.string
    }

    public func write(_ text: String, for key: String) throws {
        do {
            _ = try storage.throwing.setItem!(prefix + key, text)
        } catch {
            throw StateStoreError("localStorage refused \"\(prefix + key)\" (\(error)); it may be full")
        }
    }

    public func remove(_ key: String) {
        _ = try? storage.throwing.removeItem!(prefix + key)
    }
}
#endif

/// A `Persistent` of any type.
@MainActor
protocol StoredValue: AnyObject {
    var key: String { get }
    /// Writes now if there is a change.
    func save()
    /// The store has another text for it now.
    func reload()
}

/// A `Codable` value that's loaded when created and saved whenever it changes, under `key` in
/// `SavedState.store`. It's `@Observable`: UI and drawing that read it update when it changes.
///
/// ```swift
/// struct Settings: Codable { var volume = 0.8; var darkMode = false }
/// let settings = Persistent("settings", default: Settings())
/// settings.volume = 0.5                        // read and write members directly
/// Slider(value: Binding(settings, \.volume))   // or bind them
/// ```
///
/// Keep it while it should save: it stops watching for changes once released.
///
/// Changes are found by watching what encoding reads. A struct (the simple case) changes
/// through `value`. An `@Observable` class works too, if its `encode(to:)` reads the
/// properties themselves: synthesized Codable with `_name` coding keys reads the macro's
/// backing storage, which observation doesn't see, so changes would go unsaved. All the changes
/// made in one turn of the main actor are written together, once, and only if the text differs.
///
/// If the saved text can't be decoded (the type changed, say), the value starts from the
/// default and the old text is kept under `<key>.unreadable`. Give new properties defaults
/// in a hand-written `init(from:)` (`decodeIfPresent`) to keep old saves readable.
@MainActor @dynamicMemberLookup
public final class Persistent<Value: Codable>: Observable, StoredValue {
    public let key: String
    public let store: any StateStore
    private let makeDefault: () -> Value
    private let registrar = ObservationRegistrar()
    private var stored: Value
    /// The value as text when it was last loaded or saved.
    private var savedText: String?
    private var saveScheduled = false
    /// Set when watching the value for changes; cleared once a change is seen.
    private var watching = false

    public var value: Value {
        get {
            registrar.access(self, keyPath: \.value)
            return stored
        }
        set {
            registrar.withMutation(of: self, keyPath: \.value) { stored = newValue }
        }
    }

    public subscript<Member>(dynamicMember keyPath: WritableKeyPath<Value, Member>) -> Member {
        get { value[keyPath: keyPath] }
        set { value[keyPath: keyPath] = newValue }
    }

    /// The last error saving, if the most recent save failed.
    public private(set) var lastError: (any Error)?

    public init(_ key: String, store: (any StateStore)? = nil, default makeDefault: @escaping @autoclosure () -> Value) {
        self.key = key
        self.store = store ?? SavedState.store
        self.makeDefault = makeDefault
        let liveKey = SavedState.LiveKey(store: ObjectIdentifier(self.store), key: key)
        if SavedState.live[liveKey]?.object != nil {
            clientAPIUsageError("two Persistent values are saving under the key \"\(key)\" at once, so each overwrites "
                                + "the other's saves; give each its own key, or share one Persistent")
        }
        var loaded: Value?
        if let saved = self.store.read(key) {
            do {
                loaded = try JSON.decode(Value.self, from: saved)
            } catch {
                print("Jynx: saved state \"\(key)\" couldn't be read (\(error)); starting from the default")
                try? self.store.write(saved, for: key + ".unreadable")
            }
        }
        stored = loaded ?? makeDefault()
        SavedState.live = SavedState.live.filter { $0.value.object != nil }
        SavedState.live[liveKey] = SavedState.WeakObject(object: self)
        savedText = encodeWatching()  // a default isn't written until it changes
    }

    /// Back to the default value (saved like any change).
    public func reset() {
        value = makeDefault()
    }

    /// Writes now if anything changed since the last save.
    public func save() {
        saveScheduled = false
        SavedState.pending[ObjectIdentifier(self)] = nil
        guard let text = encodeWatching(), text != savedText else { return }
        do {
            try store.write(text, for: key)
            savedText = text
            lastError = nil
        } catch {
            lastError = error
            print("Jynx: couldn't save \"\(key)\": \(error)")
        }
    }

    /// Takes over what the store has now. Text that can't be decoded is put aside, as when starting,
    /// and the value stays as it is.
    func reload() {
        var new: Value?
        if let text = store.read(key) {
            do {
                new = try JSON.decode(Value.self, from: text)
            } catch {
                print("Jynx: the new saved state \"\(key)\" couldn't be read (\(error)); keeping the value there is")
                try? store.write(text, for: key + ".unreadable")
                lastError = error
                return
            }
        }
        value = new ?? makeDefault()
        savedText = encodeWatching()
    }

    /// Encodes the value, tracking everything encoding reads so the next change schedules a save.
    private func encodeWatching() -> String? {
        watching = true
        return withObservationTracking {
            do {
                return try JSON.encode(value, pretty: true)
            } catch {
                clientAPIUsageError("Persistent \"\(key)\" can't be saved: encoding it failed (\(error))")
                return nil
            }
        } onChange: { [weak self] in
            // Runs as the change is made (before it's stored), possibly off the main actor.
            Task { @MainActor in self?.changed() }
        }
    }

    private func changed() {
        guard watching, !saveScheduled else { return }
        watching = false
        saveScheduled = true
        // Held strongly, so a change still gets written if the app lets go of this first.
        SavedState.pending[ObjectIdentifier(self)] = { self.save() }
        // Every change made before this task runs goes into the same write.
        Task { @MainActor [weak self] in
            guard let self, self.saveScheduled else { return }
            self.save()
        }
    }
}
