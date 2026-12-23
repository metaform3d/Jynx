import Jynx
import JynxUI2
import Observation

@Observable @MainActor
final class Todo {
    let title: String
    var isDone = false
    init(_ title: String) { self.title = title }
}

@Observable @MainActor
final class TodoList {
    var items: [Todo] = []
    var isEditing = true
}

/// How the UI may edit the list, and what that does.
extension TodoList: ListModel {
    var behaviors: ListBehaviors { isEditing ? [.move, .delete] : [] }
    func delete(_ item: Todo) { items.remove(item) }
    func move(_ item: Todo, to index: Int) { items.move(item, to: index) }
}

@Observable @MainActor
final class TodoModel {
    let tasks = TodoList()
    private var added = 0

    init() {
        for title in ["Drag a row by its grip", "Delete one with its X", "Tick this, then move it: the tick goes along"] {
            tasks.items.append(Todo(title))
        }
    }

    func add() {
        added += 1
        tasks.items.append(Todo("New task \(added)"))
    }

    func clearDone() { tasks.items.removeAll { $0.isDone } }
}

extension TodoModel {
    var status: String { "\(tasks.items.filter { !$0.isDone }.count) left" }
    var hasDone: Bool { tasks.items.contains { $0.isDone } }
    var isEmpty: Bool { tasks.items.isEmpty }
}

/// An editable list: the model says how it can be edited, and makes the changes.
@main
struct UI2ListDemo: App {
    static let config = AppConfig(title: "JynxUI2 list", width: 420, height: 340, frames: .onDemand)

    let context: AppContext
    let layout: Layout<TodoModel>

    init(context: AppContext) {
        self.context = context
        let row: UIElement<Todo> = .hStack([.toggle(\.isDone, size: 20), .text(\.title), .hSpacer()])
            .padding(horizontal: 10, vertical: 7)
            .background(Color(hex: 0x374151), cornerRadius: 8)
        layout = Layout(TodoModel(), .vStack(gap: 14, [
            .hStack([.text("Tasks", size: 20), .hSpacer(), .text(\.status), .text("Edit"), .toggle(\.tasks.isEditing)]),
            .list(row, \.tasks),
            .text("Nothing to do!").show(\.isEmpty),
            .hStack([
                .button("Add") { $0.add() },
                .button("Clear done") { $0.clearDone() }.enable(\.hasDone),
            ]),
        ]).padding(20))
        layout.show(in: context)
    }

    func update(_ time: FrameTime) {
        let scale = context.displayScale
        layout.arrange(in: Rect(x: 0, y: 0, width: Double(context.width) / scale, height: Double(context.height) / scale), scale: scale)
    }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: Color(hex: 0x1F2937)) { _ in }
    }
}
