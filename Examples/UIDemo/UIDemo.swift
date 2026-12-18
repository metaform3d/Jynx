import Jynx
import Observation

@Observable @MainActor
final class Task_: Identifiable {
    let id: Int
    var title: String
    var done = false

    init(id: Int, title: String, done: Bool = false) {
        self.id = id; self.title = title; self.done = done
    }
}

@Observable @MainActor
final class TodoModel {
    var tasks: [Task_] = []
    var draft = ""
    var hideDone = false
    var zoom = 1.0
    var darkMode = false
    private var nextID = 0

    init() {
        for (title, done) in [("Write the JynxUI node tree", true), ("Type a task in the field above", false),
                              ("Press Tab to move between controls", false),
                              ("A long task title wraps onto more than one line when the window is too narrow to fit it", false)] {
            add(title, done: done)
        }
    }

    var visibleTasks: [Task_] { hideDone ? tasks.filter { !$0.done } : tasks }
    var remaining: Int { tasks.filter { !$0.done }.count }

    func add(_ title: String, done: Bool = false) {
        let title = title.trimmingSpaces
        guard !title.isEmpty else { return }
        tasks.append(Task_(id: nextID, title: title, done: done))
        nextID += 1
    }

    func addDraft() {
        add(draft)
        draft = ""
    }

    func remove(_ task: Task_) { tasks.removeAll { $0 === task } }
    func clearDone() { tasks.removeAll { $0.done } }
}

extension String {
    var trimmingSpaces: String {
        String(drop(while: { $0 == " " }).reversed().drop(while: { $0 == " " }).reversed())
    }
}

/// JynxUI tour: a to-do list with a text field, buttons, checkboxes, a switch, a slider,
/// a scrolling keyed list, custom drawing, a theme switch, and a footer that rearranges
/// itself (SizeSelector) when the window is too narrow for one row. All updates come from the
/// @Observable model; frames are drawn only when something changes.
@main
struct UIDemo: App {
    static let config = AppConfig(title: "Jynx UI", width: 560, height: 680, frames: .onDemand)

    init(context: AppContext) {
        let model = TodoModel()
        let ui = UILayer(context: context) {
            VStack(spacing: 14) {
                HStack {
                    Label("Things to do").font(size: 26)
                    Spacer()
                    CanvasView(width: 34, height: 34) { canvas, r in
                        // Progress ring: share of tasks done.
                        let total = model.tasks.count, done = total - model.remaining
                        let cx = r.x + r.width / 2, cy = r.y + r.height / 2
                        canvas.strokeCircle(x: cx, y: cy, radius: 13, color: Color(hex: 0x8890A0, alpha: 0.3), lineWidth: 4)
                        if done > 0 {
                            var arc = Path()
                            arc.arc(centerX: cx, centerY: cy, radius: 13, start: -Double.pi / 2,
                                    end: -Double.pi / 2 + 2 * Double.pi * Double(done) / Double(max(total, 1)))
                            canvas.stroke(arc, color: Color(hex: 0x29B36B), lineWidth: 4)
                        }
                    }
                    Label { model.remaining == 1 ? "1 left" : "\(model.remaining) left" }.foreground(\.mutedText)
                }

                HStack {
                    TextField(text: Binding(model, \.draft), placeholder: "Add a task…") { model.addDraft() }.flex()
                    Button("Add") { model.addDraft() }.disabled { model.draft.trimmingSpaces.isEmpty }
                }

                ScrollView {
                    ForEach({ model.visibleTasks }, id: \.id, spacing: 8) { task in
                        HStack(spacing: 12) {
                            Toggle(isOn: Binding(task, \.done))
                            Label { task.title }
                                .foreground { theme in task.done ? theme.mutedText : theme.text }
                                .wrap().flex()
                            Button("Delete", style: .plain) { model.remove(task) }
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
                        Toggle("Hide finished", isOn: Binding(model, \.hideDone), style: .switch)
                        Toggle("Dark", isOn: Binding(model, \.darkMode), style: .switch)
                        Spacer()
                        Button("Clear finished", style: .secondary) { model.clearDone() }
                            .disabled { model.remaining == model.tasks.count }
                    }
                    VStack(spacing: 10) {
                        HStack(spacing: 16) {
                            Toggle("Hide finished", isOn: Binding(model, \.hideDone), style: .switch)
                            Toggle("Dark", isOn: Binding(model, \.darkMode), style: .switch)
                        }
                        Button("Clear finished", style: .secondary) { model.clearDone() }
                            .disabled { model.remaining == model.tasks.count }
                    }
                }
                HStack(spacing: 12) {
                    Label("Zoom")
                    Slider(value: Binding(model, \.zoom), in: 0.75...1.5, step: 0.05).flex()
                    Label { "\(Int((model.zoom * 100).rounded()))%" }.frame(width: 44).textAlign(.right)
                }
            }
            .padding(20)
        }
        ui.zoom = { model.zoom }
        ui.theme = { model.darkMode ? .dark : .light }  // swapping it relayouts and redraws everything
        context.addLayer(ui)  // input, layout and drawing need nothing more from the app
    }
}
