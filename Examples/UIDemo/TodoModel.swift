import Jynx
import JynxUI
import Observation

@Observable
final class TodoItem: Codable {
    var title: String
    var done: Bool

    init(_ title: String, done: Bool = false) {
        self.title = title
        self.done = done
    }

    // Written out so that saving reads the properties themselves: that is how `Persistent`
    // notices when one changes. Swift's own version would read what `@Observable` keeps behind them.
    private enum CodingKeys: CodingKey { case title, done }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        done = try values.decode(Bool.self, forKey: .done)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(title, forKey: .title)
        try values.encode(done, forKey: .done)
    }
}

/// Everything saved between runs.
struct SavedTodos: Codable {
    var tasks: [TodoItem]
    var hideDone = false
    var zoom = 1.0
    var darkMode = false

    /// The first run's list.
    static var starter: SavedTodos {
        SavedTodos(tasks: [
            TodoItem("Write the JynxUI layouts", done: true),
            TodoItem("Type a task in the field above"),
            TodoItem("Drag a task by its grip"),
            TodoItem("A long task title wraps onto more than one line when the window is too narrow to fit it"),
        ])
    }
}

@Observable @MainActor
final class TodoModel {
    /// Lets the user keep the list in their own Google Drive or iCloud (in the browser).
    let userStore: UserStore
    /// Loaded from the last run (~/.local/share/jynx-ui/todo.json natively, localStorage in the
    /// browser), and saved again whenever it changes.
    let saved: Persistent<SavedTodos>
    var draft = ""  // not saved
    /// Asking before finished tasks are deleted.
    var isConfirming = false

    init() {
        userStore = UserStore(services: demoServices)
        saved = Persistent("todo", store: userStore, default: SavedTodos.starter)
    }

    func addDraft() {
        guard canAdd else { return }
        saved.tasks.append(TodoItem(trimmedDraft))
        draft = ""
    }

    func clearDone() {
        saved.tasks.removeAll { $0.done }
        isConfirming = false
    }
}

/// What the UI shows, worked out from the state.
extension TodoModel {
    private var trimmedDraft: String {
        String(draft.drop { $0 == " " }.reversed().drop { $0 == " " }.reversed())
    }
    private var finished: Int { saved.tasks.count { $0.done } }
    private var remaining: Int { saved.tasks.count - finished }

    var theme: Theme { saved.darkMode ? .dark : .light }
    var sheet: StyleSheet { .app(theme) }
    var canAdd: Bool { !trimmedDraft.isEmpty }
    var count: String { "\(remaining) left" }
    var progress: Double { saved.tasks.isEmpty ? 0 : Double(finished) / Double(saved.tasks.count) }
    var hasServices: Bool { !userStore.services.isEmpty }
    var storageTitle: String { userStore.needsAttention ? "Storage (!)" : "Storage…" }
    var isAllDone: Bool { remaining == 0 }
    var canClear: Bool { finished > 0 && !isConfirming }
    var isAskingToClear: Bool { isConfirming && finished > 0 }
    var clearQuestion: String { "Delete \(finished.counted("finished task"))?" }
    var zoomPercent: String { saved.zoom.percent() }
}

/// The tasks on show, and how the UI may edit them.
extension TodoModel: ListModel {
    var items: [TodoItem] { saved.hideDone ? saved.tasks.filter { !$0.done } : saved.tasks }
    /// With some hidden, a position on show doesn't say where a task goes among all of them.
    var behaviors: ListBehaviors { saved.hideDone ? [.delete] : [.delete, .move] }
    func delete(_ item: TodoItem) { saved.tasks.remove(item) }
    func move(_ item: TodoItem, to index: Int) { saved.tasks.move(item, to: index) }
}
