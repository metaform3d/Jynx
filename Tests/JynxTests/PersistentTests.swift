@testable import Jynx
import Glibc
import Observation
import Testing

private struct Settings: Codable, Equatable {
    var volume = 0.8
    var name = "player"
}

@Observable @MainActor
private final class Board {
    var cells: [Int] = [0, 0]
    var title = "board"
    init() {}
}

/// An isolated conformance: a main-actor class can then use the synthesized-style code plainly.
extension Board: @MainActor Codable {
    enum CodingKeys: String, CodingKey { case cells, title }

    convenience init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        cells = try container.decode([Int].self, forKey: .cells)
        title = try container.decode(String.self, forKey: .title)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cells, forKey: .cells)
        try container.encode(title, forKey: .title)
    }
}

/// Lets queued main-actor tasks (the scheduled save) run.
@MainActor
private func settle() async {
    for _ in 0..<20 { await Task.yield() }
}

@MainActor @Suite struct PersistentTests {
    @Test func startsFromDefaultAndSavesChanges() async throws {
        let store = MemoryStateStore()
        var settings: Persistent<Settings>? = Persistent("settings", store: store, default: Settings())
        #expect(settings?.volume == 0.8)
        await settle()
        #expect(store.read("settings") == nil)  // nothing written until something changes

        settings?.volume = 0.5
        settings?.name = "ann"  // same turn: one write
        await settle()
        let saved = try #require(store.read("settings"))
        #expect(try JSON.decode(Settings.self, from: saved) == Settings(volume: 0.5, name: "ann"))

        settings = nil  // a second one under the same key while this lives would be a mistake
        let again = Persistent("settings", store: store, default: Settings())
        #expect(again.value == Settings(volume: 0.5, name: "ann"))
    }

    @Test func twoAtOnceUnderOneKeyIsReported() {
        let store = MemoryStateStore()
        let first = Persistent("settings", store: store, default: Settings())
        let errors = usageErrors { _ = Persistent("settings", store: store, default: Settings()) }
        #expect(errors.count == 1 && errors[0].contains("\"settings\""))
        #expect(usageErrors { _ = Persistent("other", store: store, default: Settings()) }.isEmpty)
        #expect(usageErrors { _ = Persistent("settings", store: MemoryStateStore(), default: Settings()) }.isEmpty)
        withExtendedLifetime(first) {}
    }

    @Test func unencodableValuesAreReported() {
        let errors = usageErrors { _ = Persistent("nan", store: MemoryStateStore(), default: Double.nan) }
        #expect(errors.count == 1 && errors[0].contains("can't be saved"))
    }

    @Test func keepsWatchingAfterEachSave() async throws {
        let store = MemoryStateStore()
        let count = Persistent("count", store: store, default: 0)
        for n in 1...3 {
            count.value += 1
            await settle()
            #expect(store.read("count") == "\(n)")
        }
    }

    @Test func savesChangesInsideObservableClasses() async throws {
        let store = MemoryStateStore()
        let board = Persistent("board", store: store, default: Board())
        board.value.cells[1] = 7  // no write to `value` itself
        await settle()
        #expect(try JSON.parse(store.read("board") ?? "") == .object(["cells": .array([.int(0), .int(7)]), "title": .string("board")]))
        board.value.title = "renamed"
        await settle()
        #expect(store.read("board")?.contains("renamed") == true)
    }

    @Test func isObservable() async {
        let settings = Persistent("settings", store: MemoryStateStore(), default: Settings())
        final class Flag: @unchecked Sendable { var isSet = false }
        let changed = Flag()
        withObservationTracking { _ = settings.volume } onChange: { changed.isSet = true }
        settings.volume = 0.1
        #expect(changed.isSet)
    }

    @Test func saveAllWritesPendingChanges() async {
        let store = MemoryStateStore()
        var settings: Persistent<Settings>? = Persistent("settings", store: store, default: Settings())
        settings!.volume = 0.25
        await Task.yield()  // the change is seen...
        settings = nil      // ...and the app lets go before its save runs
        SavedState.saveAll()
        #expect(store.read("settings")?.contains("0.25") == true)
    }

    @Test func unreadableTextFallsBackToDefault() {
        let store = MemoryStateStore(["settings": #"{"volume":"loud"}"#])
        let settings = Persistent("settings", store: store, default: Settings())
        #expect(settings.value == Settings())
        #expect(store.read("settings.unreadable") == #"{"volume":"loud"}"#)
    }

    @Test func resetGoesBackToDefault() async {
        let store = MemoryStateStore()
        let settings = Persistent("settings", store: store, default: Settings())
        settings.volume = 0
        settings.reset()
        #expect(settings.value == Settings())
    }

    @Test func fileStore() throws {
        var template = Array("/tmp/jynx-state-XXXXXX".utf8CString)
        let base = String(cString: try #require(mkdtemp(&template)))
        let store = FileStateStore(directory: base + "/nested/app")
        #expect(store.read("missing") == nil)
        try store.write("{\"a\":1}", for: "save/slot 1")
        #expect(store.path(for: "save/slot 1") == base + "/nested/app/save%2Fslot%201.json")
        #expect(store.read("save/slot 1") == "{\"a\":1}")
        try store.write("2", for: "save/slot 1")
        #expect(store.read("save/slot 1") == "2")
        store.remove("save/slot 1")
        #expect(store.read("save/slot 1") == nil)
        #expect(FileStateStore.fileName("..") == "%2E.")
        rmdir(base + "/nested/app"); rmdir(base + "/nested"); rmdir(base)
    }
}

/// The `clientAPIUsageError` messages `body` causes (instead of stopping).
@MainActor
func usageErrors(_ body: () -> Void) -> [String] {
    final class Log { var messages: [String] = [] }
    let log = Log()
    let previous = APIUsageErrors.handler
    APIUsageErrors.handler = { log.messages.append($0) }
    defer { APIUsageErrors.handler = previous }
    body()
    return log.messages
}
