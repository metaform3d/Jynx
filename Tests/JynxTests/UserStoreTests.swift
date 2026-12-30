@testable import Jynx
import Testing

/// An account with a service: what several devices share.
@MainActor
private final class Account {
    var text: String?
    var version = 0
    /// Runs once, just before the next save: another device getting in between.
    var beforeSave: (() -> Void)?
}

@MainActor
private final class FakeConnection: UserStoreConnection {
    var account: Account
    var isSignedIn = false
    var remembersSignIn = false
    var signInError: UserStoreError?
    var isOffline = false
    var saves = 0

    init(_ account: Account) { self.account = account }

    func restore() async -> Bool { isSignedIn = remembersSignIn; return isSignedIn }
    func prepare() async throws {}
    func signIn(choosingAccount: Bool, _ done: @escaping @MainActor (Result<Void, any Error>) -> Void) {
        if let signInError { return done(.failure(signInError)) }
        isSignedIn = true
        done(.success(()))
    }
    func signOut() { isSignedIn = false }

    private func check() throws {
        guard isSignedIn else { throw UserStoreError.notSignedIn }
        if isOffline { throw UserStoreError.failed("no connection") }
    }
    func load() async throws -> (text: String, version: String)? {
        try check()
        await Task.yield()
        return account.text.map { ($0, "\(account.version)") }
    }
    func save(_ text: String, replacing version: String?) async throws {
        try check()
        if let other = account.beforeSave { account.beforeSave = nil; other() }
        guard version == (account.text == nil ? nil : "\(account.version)") else { throw UserStoreError.changedMeanwhile }
        account.text = text
        account.version += 1
        saves += 1
    }
    func delete() async throws { try check(); account.text = nil }
}

/// One browser: what it stores, and the app running in it.
@MainActor
private final class Device {
    let storage = MemoryStateStore()
    let google: FakeConnection, iCloud: FakeConnection
    private(set) var store: UserStore

    init(google: Account = Account(), iCloud: Account = Account()) {
        self.google = FakeConnection(google)
        self.iCloud = FakeConnection(iCloud)
        store = UserStore("user", device: storage, connections: [(.google, self.google), (.iCloud, self.iCloud)])
    }

    /// The page is loaded again.
    func restart() { store = UserStore("user", device: storage, connections: [(.google, google), (.iCloud, iCloud)]) }

    func use(_ place: UserStore.Place) async { store.use(place); await store.finishWork() }
    func sync() async { store.syncNow(); await store.finishWork() }
}

@MainActor
@Suite struct UserStoreTests {
    private let account = Account()

    @Test func startsOnTheDeviceUnderTheSameKeys() throws {
        let device = Device()
        #expect(device.store.place == .local && device.store.status == .local && !device.store.needsAttention)
        try device.store.write("1", for: "a")
        #expect(device.storage.read("a") == "1")
    }

    @Test func movingUpTakesEverythingAlong() async throws {
        let one = Device(google: account), two = Device(google: account)
        try one.storage.write("old", for: "a")  // from before the app used a UserStore
        #expect(one.store.read("a") == "old")
        try one.store.write("1", for: "b")
        await one.use(.google)
        #expect(one.store.place == .google && one.store.status == .synced && one.store.leftover == nil)
        await two.use(.google)
        #expect(two.store.read("a") == "old" && two.store.read("b") == "1")
        #expect(two.google.saves == 0)  // nothing to add
    }

    @Test func nothingChangesIfTheUserDoesntSignIn() async throws {
        let device = Device()
        try device.store.write("1", for: "a")
        device.google.signInError = .failed("closed")
        await device.use(.google)
        #expect(device.store.place == .local && device.store.notice == "closed" && device.store.read("a") == "1")
    }

    @Test func changesGoBothWays() async throws {
        let one = Device(google: account), two = Device(google: account)
        try one.store.write("1", for: "a")
        try one.store.write("1", for: "b")
        await one.use(.google)
        await two.use(.google)
        try one.store.write("2", for: "a")
        try two.store.write("2", for: "b")
        await one.sync()
        await two.sync()
        await one.sync()
        for device in [one, two] {
            #expect(device.store.read("a") == "2" && device.store.read("b") == "2" && device.store.status == .synced)
        }
        one.store.remove("a")
        await one.sync()
        await two.sync()
        #expect(two.store.read("a") == nil && two.store.read("b") == "2")
    }

    @Test func theUserSettlesConflicts() async throws {
        for side in [UserStore.Side.device, .service] {
            let account = Account()
            let one = Device(google: account), two = Device(google: account)
            try one.store.write("one", for: "a")
            try two.store.write("two", for: "a")
            try two.store.write("only two", for: "b")
            await one.use(.google)
            await two.use(.google)
            #expect(two.store.status == .conflict(["a"]) && two.store.needsAttention)
            #expect(two.store.read("a") == "two" && account.version == 1)  // nothing is touched before that
            two.store.resolve(keeping: side)
            await two.store.finishWork()
            await one.sync()
            let kept = side == .device ? "two" : "one", other = side == .device ? "one" : "two"
            #expect(two.store.status == .synced)
            #expect(one.store.read("a") == kept && two.store.read("a") == kept && one.store.read("b") == "only two")
            #expect(two.storage.read("a.replaced") == other)
            #expect(account.text?.contains("replaced") == false)
        }
    }

    @Test func aSaveInBetweenIsTakenIn() async throws {
        let one = Device(google: account), two = Device(google: account)
        try one.store.write("1", for: "a")
        await one.use(.google)
        await two.use(.google)
        try one.store.write("2", for: "a")
        account.beforeSave = { [account] in
            var document = try! UserDocument(text: account.text!)
            document.items["b"] = "new"
            account.text = try! document.text()
            account.version += 1
        }
        await one.sync()
        #expect(one.store.status == .synced && one.store.read("b") == "new")
        await two.sync()
        #expect(two.store.read("a") == "2" && two.store.read("b") == "new")
    }

    @Test func offlineChangesWait() async throws {
        let one = Device(google: account), two = Device(google: account)
        await one.use(.google)
        await two.use(.google)
        one.google.isOffline = true
        try one.store.write("1", for: "a")
        await one.sync()
        #expect(one.store.status == .failed("no connection"))
        one.google.isOffline = false
        await one.sync()
        await two.sync()
        #expect(two.store.read("a") == "1")
    }

    @Test func afterARestartItSignsInAgainOnlyIfItMust() async throws {
        let one = Device(google: account), two = Device(google: account)
        await one.use(.google)
        await two.use(.google)
        try two.store.write("1", for: "a")
        await two.sync()
        one.google.isSignedIn = false
        one.restart()
        await one.store.finishWork()
        #expect(one.store.place == .google && one.store.status == .signedOut)
        try one.store.write("mine", for: "b")
        await one.use(.google)
        #expect(one.store.status == .synced && one.store.read("a") == "1")
        one.google.remembersSignIn = true
        one.restart()
        await one.store.finishWork()
        #expect(one.store.status == .synced)
        await two.sync()
        #expect(two.store.read("b") == "mine")
    }

    @Test func movingDownKeepsTheDataAndTheCopyUntilToldOtherwise() async throws {
        let one = Device(google: account), two = Device(google: account)
        try one.store.write("1", for: "a")
        await one.use(.google)
        await two.use(.google)
        try two.store.write("2", for: "a")
        await two.sync()
        await one.use(.local)
        #expect(one.store.place == .local && one.store.status == .local)
        #expect(one.store.read("a") == "2")  // the latest came along
        #expect(one.store.leftover == .google && account.text != nil && one.store.canDeleteLeftover)
        one.store.deleteLeftover()
        await one.store.finishWork()
        #expect(account.text == nil && one.store.leftover == nil && !one.google.isSignedIn)
        await two.sync()  // still uses it, so it puts it back
        #expect(two.store.read("a") == "2" && account.text != nil)
    }

    @Test func movesFromOneServiceToTheOther() async throws {
        let device = Device(google: account)
        try device.store.write("1", for: "a")
        await device.use(.google)
        await device.use(.iCloud)
        #expect(device.store.place == .iCloud && device.store.status == .synced && device.store.leftover == .google)
        #expect(device.iCloud.account.text?.contains("\"a\"") == true)
    }

    @Test func aMoveWaitsUntilTheLatestCanBeFetched() async throws {
        let device = Device(google: account)
        try device.store.write("1", for: "a")
        await device.use(.google)
        device.google.isOffline = true
        await device.use(.local)
        #expect(device.store.place == .google && device.store.notice != nil)
    }

    @Test func anotherAccountIsNotTakenForTheSame() async throws {
        let other = Account()
        let one = Device(google: account), two = Device(google: other)
        try one.store.write("mine", for: "a")
        await one.use(.google)
        try two.store.write("theirs", for: "a")
        try two.store.write("theirs", for: "b")
        await two.use(.google)
        one.google.account = other  // signs in to the wrong one
        await one.sync()
        #expect(one.store.status == .conflict(["a"]) && one.store.read("a") == "mine")
    }

    @Test func aNewerFormatIsLeftAlone() async throws {
        account.text = #"{"format":2,"id":"x","items":{}}"#
        let device = Device(google: account)
        try device.store.write("1", for: "a")
        await device.use(.google)
        #expect(device.store.needsAttention && account.version == 0 && device.store.read("a") == "1")
    }

    @Test func persistentValuesFollow() async throws {
        let one = Device(google: account), two = Device(google: account)
        let mine = Persistent("list", store: one.store, default: [Int]()), theirs = Persistent("list", store: two.store, default: [Int]())
        mine.value = [1]
        await one.use(.google)
        await two.use(.google)
        #expect(theirs.value == [1])
        theirs.value.append(2)  // not saved yet when the sync starts
        await two.sync()
        await one.sync()
        #expect(mine.value == [1, 2])
        mine.value.append(3)
        await one.sync()
        await two.sync()
        #expect(theirs.value == [1, 2, 3])
        let saves = one.google.saves + two.google.saves
        for _ in 0..<20 { await Task.yield() }
        await one.sync()
        await two.sync()
        #expect(one.google.saves + two.google.saves == saves)  // taking a value over isn't a change
    }

    @Test func aValueThatCantBeReadIsPutAside() async throws {
        let device = Device(google: account)
        let list = Persistent("list", store: device.store, default: [7])
        account.text = #"{"format":1,"id":"x","items":{"list":"{}"}}"#
        await device.use(.google)
        #expect(list.value == [7] && list.lastError != nil)
        #expect(device.storage.read("list.unreadable") == "{}")
    }
}
