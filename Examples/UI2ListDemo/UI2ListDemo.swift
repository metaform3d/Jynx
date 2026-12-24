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
    /// For fingers rather than a mouse.
    var isTouch = false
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
    var sheet: StyleSheet { isTouch ? .app(.dark).forTouch() : .app(.dark) }
    var status: String { "\(tasks.items.filter { !$0.isDone }.count) left" }
    var hasDone: Bool { tasks.items.contains { $0.isDone } }
    var isEmpty: Bool { tasks.items.isEmpty }
}

extension StyleTag {
    static let page = StyleTag("page")
    static let row = StyleTag("row")
    static let title = StyleTag("title")
    static let info = StyleTag("info")
    static let actions = StyleTag("actions")
}

/// What the layout's tags look like.
extension StyleSheet {
    static func app(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(theme)
        sheet.add(.page) { $0.padding = EdgeInsets(all: 20); $0.gap.height = 14 }
        sheet.add(.row) { $0.padding = EdgeInsets(horizontal: 10, vertical: 7); $0.fill = theme.surface; $0.cornerRadius = 8 }
        sheet.add(.title) { $0.text.size = 20 }
        sheet.add(.actions) { $0.gap.width = 8 }
        sheet.add(.info) { $0.text.color = theme.mutedText }
        return sheet
    }

    /// The same with larger controls, farther apart.
    func forTouch() -> StyleSheet {
        var sheet = self
        sheet.add(.button) { $0.minSize = Size(width: 80, height: 44) }
        sheet.add(.checkbox) { $0.minSize = Size(width: 28, height: 28) }
        sheet.add(.list) { $0[ListStyle.self].gripWidth = 36; $0[ListStyle.self].deleteWidth = 36 }
        sheet.add(.actions) { $0.gap.width = 16 }
        sheet.add(.row) { $0.padding = EdgeInsets(horizontal: 14, vertical: 12) }
        return sheet
    }
}

/// An editable list: the model says how it can be edited, and makes the changes.
@main
struct UI2ListDemo: App {
    static let config = AppConfig(title: "JynxUI2 list", width: 420, height: 340, frames: .onDemand)

    let context: AppContext
    let layout: Layout<TodoModel>

    init(context: AppContext) {
        self.context = context
        let row: UIElement<Todo> = .hStack(.row, [.toggle(\.isDone), .text(\.title), .hSpacer()])
        layout = Layout(TodoModel(), style: \.sheet, .vStack(.page, [
            .hStack([.text("Tasks", .title), .hSpacer(), .text(\.status, .info), .text("Edit"), .toggle(\.tasks.isEditing)]),
            .list(row, \.tasks),
            .text("Nothing to do!", .info).show(\.isEmpty),
            .hStack(.actions, [
                .button("Add") { $0.add() },
                .button("Clear done", .secondary) { $0.clearDone() }.enable(\.hasDone),
                .hSpacer(), .text("Touch"), .toggle(\.isTouch),
            ]),
        ]))
        layout.show(in: context)
    }

    func update(_ time: FrameTime) {
        let scale = context.displayScale
        layout.arrange(in: Rect(x: 0, y: 0, width: Double(context.width) / scale, height: Double(context.height) / scale), scale: scale)
    }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: Theme.dark.background) { _ in }
    }
}
