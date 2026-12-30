// Saved state that can follow its user from one device to another, in their own Google or Apple account.
import JynxCore
import Observation

/// A store for the user's own data, which they can choose to keep in their Google Drive or iCloud.
/// It starts in the ordinary store (the browser's localStorage), under the same keys.
///
///     let userStore = UserStore(services: [.google(clientID: "...apps.googleusercontent.com")])
///     let tasks = Persistent("tasks", store: userStore, default: Tasks())
///     ...
///     context.showUserStoreDialog(userStore)  // in JynxUI: lets the user choose
///
/// The copy on the device is always there and is the one the app works with, so it starts at once and works
/// offline. With a service, the two are brought up to date with each other: after signing in, after changes,
/// and on returning to the page. A `Persistent` whose value came from another device changes by itself.
/// Nothing is merged inside a value: if one was changed in both places, the user is asked which to
/// keep, and the other is kept on the device under `<key>.replaced`.
///
/// Signing in is the service's own, in its own window; the app never sees a password. It lasts for a
/// limited time (an hour with Google), and only a click can renew it: show something that opens the
/// dialog while `needsAttention`. Until then changes wait on the device.
///
/// The services work only in the browser. Natively this is the ordinary store.
@Observable @MainActor
public final class UserStore: StateStore {
    public enum Place: String, Sendable, Codable, CaseIterable {
        /// Only on this device.
        case local
        /// The app's hidden folder in the user's Google Drive.
        case google
        /// The app's private database in the user's iCloud.
        case iCloud
    }

    public enum Status: Equatable, Sendable {
        /// On this device only.
        case local
        /// The user has to sign in again before anything is sent or fetched.
        case signedOut
        case syncing
        /// The same here and in the service, as of the last time they were compared.
        case synced
        /// These keys were changed both here and there: see `resolve(keeping:)`.
        case conflict([String])
        /// It is tried again after the next change, and on returning to the page.
        case failed(String)
    }

    /// Whose value to keep when both have changed.
    public enum Side: Sendable { case device, service }

    /// Where the data is kept, besides on this device.
    public private(set) var place: Place
    public private(set) var status: Status
    /// Why the last attempt to sign in or to move did nothing.
    public private(set) var notice: String?
    /// The service the data was moved from, where there is still a copy: see `deleteLeftover()`.
    public private(set) var leftover: Place?
    /// The services the user can choose, in the order the app gave them.
    public let services: [Place]
    /// Those that can be signed in to now. Empty until `prepare()`.
    public private(set) var ready: Set<Place> = []

    /// Whether there is something only the user can put right.
    public var needsAttention: Bool {
        switch status {
        case .signedOut, .conflict, .failed: true
        case .local, .syncing, .synced: false
        }
    }

    /// What has to be remembered between runs.
    struct Record: Codable, Equatable {
        var place = Place.local
        /// Every key stored here.
        var keys: Set<String> = []
        /// Which document `synced` is about: another account has another one.
        var document: String?
        /// A hash of each value as it was when it was last the same here and there.
        var synced: [String: String] = [:]
    }

    @ObservationIgnored private let device: any StateStore
    @ObservationIgnored private let recordKey: String
    @ObservationIgnored private var record: Record { didSet { if record != oldValue { saveRecord() } } }
    @ObservationIgnored private let connections: [Place: any UserStoreConnection]
    /// The last piece of work queued: they run one at a time.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var isSyncScheduled = false
    @ObservationIgnored private var hasPrepared = false

    private static var all: [ObjectIdentifier: SavedState.WeakObject] = [:]

    /// `name` tells apart two of them in one app. `device` is where the copy on the device is
    /// kept: `SavedState.store` if nil. A key must not also be used by a `Persistent` directly on that.
    public convenience init(_ name: String = "user", device: (any StateStore)? = nil, services: [UserStoreService]) {
        self.init(name, device: device ?? SavedState.store, connections: services.compactMap { service in
            service.connect("\(SavedState.appID)-\(name)").map { (service.place, $0) }
        })
    }

    init(_ name: String, device: any StateStore, connections: [(Place, any UserStoreConnection)]) {
        self.device = device
        let byPlace = Dictionary(connections, uniquingKeysWith: { first, _ in first })
        self.connections = byPlace
        services = connections.map(\.0)
        recordKey = name + ".userstore"
        var record = Record()
        if let text = device.read(recordKey) {
            do { record = try JSON.decode(Record.self, from: text) } catch { print("Jynx: \(recordKey) couldn't be read (\(error))") }
        }
        self.record = record
        // A service the app no longer offers: the data is on the device, so go on from there.
        let start = byPlace[record.place] == nil ? .local : record.place
        place = start
        status = start == .local ? .local : .signedOut
        Self.all = Self.all.filter { $0.value.object != nil }
        Self.all[ObjectIdentifier(self)] = SavedState.WeakObject(object: self)
        if let connection = byPlace[start] {
            enqueue { [weak self] in
                guard await connection.restore(), let self, self.place != .local else { return }
                await self.sync()
            }
        }
    }

    /// On returning to the page, there may be news from another device.
    static func syncAll() {
        for store in all.values { (store.object as? UserStore)?.syncNow() }
    }

    // MARK: StateStore

    public func read(_ key: String) -> String? {
        let text = device.read(key)
        if text != nil, Self.isShared(key) { record.keys.insert(key) }
        return text
    }

    public func write(_ text: String, for key: String) throws {
        try device.write(text, for: key)
        guard Self.isShared(key) else { return }
        record.keys.insert(key)
        scheduleSync()
    }

    public func remove(_ key: String) {
        device.remove(key)
        guard Self.isShared(key) else { return }
        scheduleSync()
    }

    /// Copies put aside are for this device only.
    private static func isShared(_ key: String) -> Bool { !key.hasSuffix(".unreadable") && !key.hasSuffix(".replaced") }

    // MARK: What the user can do

    /// Gets the services ready to be signed in to: call it before offering them. It loads Google's
    /// and Apple's own scripts, which nothing does before this unless their service is in use.
    public func prepare() {
        guard !hasPrepared else { return }
        hasPrepared = true
        for (place, connection) in connections {
            Task {
                do {
                    try await connection.prepare()
                    ready.insert(place)
                } catch {
                    hasPrepared = false  // offline, perhaps: another time
                    notice = "\(place.title) can't be used now: \(error)"
                }
            }
        }
    }

    /// Moves the data to `place`, signing in first if need be, or signs in again where it is. Call it
    /// while handling a click: browsers don't let a sign-in window open otherwise. Nothing changes
    /// until the user has signed in.
    public func use(_ place: Place) {
        notice = nil
        guard let connection = connections[place] else {
            if place == .local, self.place != .local { enqueue { [weak self] in await self?.move(to: .local) } }
            return
        }
        let isMoving = place != self.place
        let go: @MainActor () -> Void = { [weak self] in
            self?.enqueue { [weak self] in
                guard let self else { return }
                if isMoving { await self.move(to: place) } else { await self.sync() }
            }
        }
        if connection.isSignedIn { return go() }
        connection.signIn(choosingAccount: isMoving) { [weak self] result in
            switch result {
            case .success: go()
            case .failure(let error): self?.notice = "\(error)"
            }
        }
    }

    /// Brings the device and the service up to date now, if signed in.
    public func syncNow() {
        guard let connection = connections[place], connection.isSignedIn else { return }
        enqueue { [weak self] in await self?.sync() }
    }

    /// Settles a `.conflict` for every key it is about.
    public func resolve(keeping side: Side) {
        guard case .conflict = status else { return }
        enqueue { [weak self] in await self?.sync(keeping: side) }
    }

    /// Whether `deleteLeftover()` can be used: the data is safely in its new place, and the old one is still signed in to.
    public var canDeleteLeftover: Bool {
        guard let leftover, connections[leftover]?.isSignedIn == true else { return false }
        return status == .local || status == .synced
    }

    /// Deletes the copy left in the service that the data was moved from. Not done by itself, as the
    /// user's other devices may still be using it.
    public func deleteLeftover() {
        guard canDeleteLeftover, let place = leftover, let connection = connections[place] else { return }
        enqueue { [weak self] in
            do {
                try await connection.delete()
                connection.signOut()
                self?.leftover = nil
            } catch {
                self?.notice = "The copy in \(place.title) couldn't be deleted: \(error)"
            }
        }
    }

    /// Waits for what has been started so far.
    func finishWork() async { await work?.value }

    // MARK: Syncing

    private func enqueue(_ body: @escaping @MainActor () async -> Void) {
        let before = work
        work = Task {
            await before?.value
            await body()
        }
    }

    /// Soon after a change, so that several go together.
    private func scheduleSync() {
        guard !isSyncScheduled, connections[place]?.isSignedIn == true else { return }
        isSyncScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.isSyncScheduled = false
            self?.syncNow()
        }
    }

    private func move(to new: Place) async {
        let old = place
        guard new != old else { return }
        // First the latest from where it is now. If the user isn't signed in there, what is on the device has to do.
        if let connection = connections[old], connection.isSignedIn {
            await sync()
            if status != .synced, status != .signedOut {
                notice = "It hasn't been moved: first the data here and in \(old.title) must be the same."
                return
            }
        }
        flush()
        place = new
        record.place = new
        record.document = nil
        record.synced = [:]
        leftover = old == .local ? nil : old
        if new == .local { status = .local } else { await sync() }
    }

    private func sync(keeping side: Side? = nil) async {
        guard let connection = connections[place] else { return }
        guard connection.isSignedIn else { return status = .signedOut }
        status = .syncing
        do {
            // Another device can save between the reading and the writing: then start again.
            for _ in 0..<5 {
                do {
                    let conflicts = try await exchange(with: connection, keeping: side)
                    return status = conflicts.isEmpty ? .synced : .conflict(conflicts)
                } catch UserStoreError.changedMeanwhile {}
            }
            status = .failed("it keeps being changed by another device")
        } catch UserStoreError.notSignedIn {
            status = .signedOut
        } catch {
            status = .failed("\(error)")
        }
    }

    /// One round. Returns the keys that the user has to decide about, having changed nothing if there are any.
    private func exchange(with connection: any UserStoreConnection, keeping side: Side?) async throws -> [String] {
        let saved = try await connection.load()
        // From here to the saving nothing else runs.
        flush()
        var document = try saved.map { try UserDocument(text: $0.text) } ?? UserDocument()
        if document.id != record.document {
            record.document = document.id
            record.synced = [:]
        }
        var local: [String: String] = [:]
        for key in record.keys { local[key] = device.read(key) }
        let merged = UserDocument.merge(local: local, service: document.items, synced: record.synced, keeping: side)
        guard merged.conflicts.isEmpty else { return merged.conflicts }

        for (key, text) in merged.replaced { try device.write(text, for: key + ".replaced") }
        for key in Set(local.keys).union(merged.items.keys) where merged.items[key] != local[key] {
            let text = merged.items[key]
            if let text { try device.write(text, for: key) } else { device.remove(key) }
            record.synced[key] = text.map(UserDocument.hash)
            if text != nil { record.keys.insert(key) }
            for value in liveValues where value.key == key { value.reload() }
        }
        if saved == nil || merged.items != document.items {
            document.items = merged.items
            try await connection.save(document.text(), replacing: saved?.version)
        }
        // What was sent, which isn't what is on the device if that has changed again since.
        record.synced = merged.items.mapValues(UserDocument.hash)
        return []
    }

    private var liveValues: [any StoredValue] {
        SavedState.live.compactMap { $0.key.store == ObjectIdentifier(self) ? $0.value.object as? any StoredValue : nil }
    }

    /// Writes changes that values haven't saved yet.
    private func flush() {
        for value in liveValues { value.save() }
    }

    private func saveRecord() {
        do {
            try device.write(JSON.encode(record), for: recordKey)
        } catch {
            print("Jynx: couldn't save \"\(recordKey)\": \(error)")
        }
    }
}

extension UserStore.Place {
    /// What to call it in a UI.
    public var title: String {
        switch self {
        case .google: "Google Drive"
        case .iCloud: "iCloud"
        case .local:
            #if os(WASI)
            "this browser"
            #else
            "this computer"
            #endif
        }
    }
}

/// A service that a `UserStore` can use, with what the app was given when it was registered there.
/// None of it is secret: it is in the page for anyone to read.
@MainActor
public struct UserStoreService {
    let place: UserStore.Place
    /// Nil where the service can't be used (natively).
    let connect: (_ document: String) -> (any UserStoreConnection)?

    /// The app's hidden folder (`appDataFolder`) in the user's Google Drive. `clientID` is an OAuth client ID for
    /// a web application, from the Google Cloud console, which also lists the origins allowed to use it.
    public static func google(clientID: String) -> UserStoreService {
        UserStoreService(place: .google) { document in
            #if os(WASI)
            GoogleDriveConnection(clientID: clientID, document: document)
            #else
            nil
            #endif
        }
    }

    /// Which of the two databases of a CloudKit container to use.
    public enum CloudKitEnvironment: String, Sendable { case development, production }

    /// The app's private database in the user's iCloud. `container` ("iCloud.com.example.app") and
    /// `apiToken` are from Apple's CloudKit console, for members of its developer program.
    public static func iCloud(container: String, apiToken: String, environment: CloudKitEnvironment) -> UserStoreService {
        UserStoreService(place: .iCloud) { document in
            #if os(WASI)
            CloudKitConnection(container: container, apiToken: apiToken, environment: environment.rawValue, document: document)
            #else
            nil
            #endif
        }
    }
}

/// How a `UserStore` reaches a service: one document of text, in the user's account.
@MainActor
protocol UserStoreConnection: AnyObject {
    var isSignedIn: Bool { get }
    /// Picks up a sign-in from before the page was loaded again. Returns whether there was one.
    func restore() async -> Bool
    /// Loads what `signIn` needs, as that has to open its window at once.
    func prepare() async throws
    /// Opens the service's own window. `done` may never be called: the user can just close it.
    func signIn(choosingAccount: Bool, _ done: @escaping @MainActor (Result<Void, any Error>) -> Void)
    /// Forgets the sign-in on this device.
    func signOut()
    /// Nil if there is none.
    func load() async throws -> (text: String, version: String)?
    /// Throws `changedMeanwhile` if it no longer is that version (nil: there was none).
    func save(_ text: String, replacing version: String?) async throws
    func delete() async throws
}

enum UserStoreError: Error, CustomStringConvertible {
    case notSignedIn
    case changedMeanwhile
    case failed(String)

    var description: String {
        switch self {
        case .notSignedIn: "you aren't signed in"
        case .changedMeanwhile: "it was changed by another device"
        case .failed(let reason): reason
        }
    }
}

/// What is kept in the service: every key with its text.
struct UserDocument: Codable {
    var format = 1
    /// Random, to tell one account's from another's.
    var id: String
    var items: [String: String] = [:]

    init() { id = String(UInt64.random(in: .min ... .max), radix: 36) + String(UInt64.random(in: .min ... .max), radix: 36) }

    init(text: String) throws {
        do { self = try JSON.decode(UserDocument.self, from: text) } catch {
            throw UserStoreError.failed("what is stored there can't be read (\(error))")
        }
        guard format == 1 else { throw UserStoreError.failed("what is stored there is from a newer version of this app") }
    }

    func text() throws -> String { try JSON.encode(self) }

    /// FNV-1a.
    static func hash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 36)
    }

    /// Takes each key from the side that has changed it since they were the same. `conflicts` are those that both have,
    /// unless `side` says whose to take; the others' are then in `replaced`.
    static func merge(local: [String: String], service: [String: String], synced: [String: String], keeping side: UserStore.Side?)
        -> (items: [String: String], replaced: [String: String], conflicts: [String]) {
        var items: [String: String] = [:], replaced: [String: String] = [:], conflicts: [String] = []
        for key in Set(local.keys).union(service.keys) {
            let mine = local[key], theirs = service[key], before = synced[key]
            if mine == theirs || theirs.map(hash) == before {
                items[key] = mine
            } else if mine.map(hash) == before {
                items[key] = theirs
            } else if let mine, let theirs {
                switch side {
                case .device: items[key] = mine; replaced[key] = theirs
                case .service: items[key] = theirs; replaced[key] = mine
                case nil: conflicts.append(key)
                }
            } else {
                items[key] = mine ?? theirs  // removed by one and changed by the other: keep it
            }
        }
        return (items, replaced, conflicts.sorted())
    }
}
