import Jynx
import Observation

struct TodoItem: Codable, Identifiable {
    let id: Int
    var title: String
    var done = false
}

/// Everything saved between runs. A plain Codable struct: `Persistent` sees any change to it.
struct SavedTodos: Codable {
    var tasks: [TodoItem] = []
    var hideDone = false
    var zoom = 1.0
    var darkMode = false
    var nextID = 0

    /// The first run's list.
    static var starter: SavedTodos {
        var saved = SavedTodos()
        for (title, done) in [("Write the JynxUI node tree", true), ("Type a task in the field above", false),
                              ("Press Tab to move between controls", false),
                              ("A long task title wraps onto more than one line when the window is too narrow to fit it", false)] {
            saved.add(title, done: done)
        }
        return saved
    }

    mutating func add(_ title: String, done: Bool = false) {
        tasks.append(TodoItem(id: nextID, title: title, done: done))
        nextID += 1
    }
}

@Observable @MainActor
final class TodoModel {
    /// Loaded from the last run (~/.local/share/jynx-ui/todo.json natively, localStorage in the
    /// browser), and saved again whenever it changes.
    let saved = Persistent("todo", default: SavedTodos.starter)
    var draft = ""  // not saved

    var visibleTasks: [TodoItem] { saved.hideDone ? saved.tasks.filter { !$0.done } : saved.tasks }
    var remaining: Int { saved.tasks.filter { !$0.done }.count }

    func isDone(_ id: Int) -> Bool { saved.tasks.first { $0.id == id }?.done ?? false }

    /// Rows are built once per task id, so they look the current state up by id.
    func doneBinding(_ id: Int) -> Binding<Bool> {
        Binding(get: { self.isDone(id) },
                set: { done in
                    if let index = self.saved.tasks.firstIndex(where: { $0.id == id }) { self.saved.tasks[index].done = done }
                })
    }

    func addDraft() {
        let title = draft.trimmingSpaces
        guard !title.isEmpty else { return }
        saved.value.add(title)
        draft = ""
    }

    func remove(_ id: Int) { saved.tasks.removeAll { $0.id == id } }
    func clearDone() { saved.tasks.removeAll { $0.done } }
}

extension String {
    var trimmingSpaces: String {
        String(drop(while: { $0 == " " }).reversed().drop(while: { $0 == " " }).reversed())
    }
}

/// JynxUI tour: a to-do list with a text field, buttons, checkboxes, a switch, a slider,
/// a scrolling keyed list, custom drawing, a theme switch, and a footer that rearranges
/// itself (SizeSelector) when the window is too narrow for one row. All updates come from the
/// @Observable model; frames are drawn only when something changes. The list and settings are
/// saved between runs (`Persistent`).
@main
struct UIDemo: App {
    static let config = AppConfig(title: "Jynx UI", width: 560, height: 680, frames: .onDemand)

    init(context: AppContext) {
        let model = TodoModel()  // kept alive by the UI closures, and with it the saved state
        let confirmClear = Self.addClearConfirmation(context, model: model)
        let ui = UILayer(context: context) {
            VStack(spacing: 14) {
                HStack {
                    Label("Things to do").font(size: 26)
                    Spacer()
                    CanvasView(width: 34, height: 34) { canvas, r in
                        // Progress ring: share of tasks done.
                        let total = model.saved.tasks.count, done = total - model.remaining
                        let cx = r.x + r.width / 2, cy = r.y + r.height / 2
                        canvas.strokeCircle(x: cx, y: cy, radius: 13, color: Color(hex: 0x8890A0, alpha: 0.3), lineWidth: 4)
                        if done > 0 {
                            var arc = Path()
                            arc.arc(centerX: cx, centerY: cy, radius: 13, start: -Double.pi / 2,
                                    end: -Double.pi / 2 + 2 * Double.pi * Double(done) / Double(max(total, 1)))
                            canvas.stroke(arc, color: Color(hex: 0x29B36B), lineWidth: 4)
                        }
                    }
                    Capsule {  // a shape sized by its child: a pill behind the count
                        Label { model.remaining == 1 ? "1 left" : "\(model.remaining) left" }.foreground(\.mutedText)
                    }
                    .fill(\.control).padding(horizontal: 10, vertical: 3)
                }

                HStack {
                    TextField(text: Binding(model, \.draft), placeholder: "Add a task…") { model.addDraft() }.flex()
                    Button("Add") { model.addDraft() }.disabled { model.draft.trimmingSpaces.isEmpty }
                }

                ScrollView {
                    ForEach({ model.visibleTasks }, id: \.id, spacing: 8) { task in
                        HStack(spacing: 12) {
                            Toggle(isOn: model.doneBinding(task.id))
                            Label { task.title }
                                .foreground { theme in model.isDone(task.id) ? theme.mutedText : theme.text }
                                .wrap().flex()
                            Button("Delete", style: .plain) { model.remove(task.id) }
                        }
                        .padding(horizontal: 12, vertical: 8)
                        .background(\.surface, cornerRadius: 10)  // a theme colour: follows the Dark switch
                    }
                    .padding(EdgeInsets(right: 10))
                }.flex()

                Label("Nothing left to do!").foreground(Color(hex: 0x29B36B))
                    .hidden(when: { model.remaining > 0 })

                Divider()

                // One row when it fits; on a phone, the button goes under the switches.
                SizeSelector {
                    HStack(spacing: 16) {
                        Toggle("Hide finished", isOn: Binding(model.saved, \.hideDone), style: .switch)
                        Toggle("Dark", isOn: Binding(model.saved, \.darkMode), style: .switch)
                        Spacer()
                        Button("Clear finished", style: .secondary, action: confirmClear)
                            .disabled { model.remaining == model.saved.tasks.count }
                    }
                    VStack(spacing: 10) {
                        HStack(spacing: 16) {
                            Toggle("Hide finished", isOn: Binding(model.saved, \.hideDone), style: .switch)
                            Toggle("Dark", isOn: Binding(model.saved, \.darkMode), style: .switch)
                        }
                        Button("Clear finished", style: .secondary, action: confirmClear)
                            .disabled { model.remaining == model.saved.tasks.count }
                    }
                }
                HStack(spacing: 12) {
                    Label("Zoom")
                    Slider(value: Binding(model.saved, \.zoom), in: 0.75...1.5, step: 0.05).flex()
                    Label { "\(Int((model.saved.zoom * 100).rounded()))%" }.frame(width: 44).textAlign(.right)
                }
            }
            .padding(20)
        }
        ui.zoom = { model.saved.zoom }
        ui.theme = { model.saved.darkMode ? .dark : .light }  // swapping it relayouts and redraws everything
        context.addLayer(ui)  // input, layout and drawing need nothing more from the app
    }

    /// A modal asking before finished tasks are deleted. Returns the action that shows it.
    static func addClearConfirmation(_ context: AppContext, model: TodoModel) -> @MainActor () -> Void {
        let finished = { model.saved.tasks.count - model.remaining }
        // Not opaque: the dimmed list shows around the panel, and clicks there are blocked.
        let dialog = UILayer(context: context, opaque: false) {
            VStack(alignment: .center, justify: .center) {
                VStack(spacing: 14) {
                    Label("Clear finished tasks?").font(size: 18)
                    Label { finished() == 1 ? "1 finished task will be deleted." : "\(finished()) finished tasks will be deleted." }
                        .wrap().foreground(\.mutedText)
                    HStack { Spacer(); DismissButtons() }  // X (or Escape) cancels; the check mark clears
                }
                .padding(20).frame(width: 300).background(\.surface, cornerRadius: 12).border(\.border)
            }.padding(16)
        }
        dialog.zoom = { model.saved.zoom }
        dialog.theme = { model.saved.darkMode ? .dark : .light }
        context.addModalLayer("clear finished", dialog)
        return {
            context.showModalLayer("clear finished", [.fade]) { result in
                if result == .ok { model.clearDone() }
            }
        }
    }
}
