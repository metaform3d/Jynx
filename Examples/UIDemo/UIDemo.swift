import Jynx
import JynxUI2

/// JynxUI2 tour: a to-do list with a text field, buttons, checkboxes, switches, a slider, a
/// scrolling list that can be edited, custom drawing, and light and dark themes. The layout is
/// one expression; what it shows and does is in the model (TodoModel.swift). Frames are drawn
/// only when something changes. The list and settings are saved between runs (`Persistent`).
@main
struct UIDemo: App {
    static let config = AppConfig(title: "Jynx UI", width: 560, height: 680, frames: .onDemand)

    let context: AppContext
    let layout: Layout<TodoModel>

    init(context: AppContext) {
        self.context = context

        let row: UIElement<TodoItem> = .hStack(gap: 12, [
            .toggle(\.done),
            .text(\.title, color: \.titleColor),
            .hSpacer(),
        ])
        .padding(horizontal: 12, vertical: 8)
        .background(\.surface, cornerRadius: 10)

        layout = Layout(TodoModel(), theme: \.theme, .vStack(gap: 14, [
            .hStack([
                .text("Things to do", size: 26),
                .hSpacer(),
                .progressRing(\.progress),
                .text(\.count, color: \.mutedText)
                    .padding(horizontal: 10, vertical: 3)
                    .background(\.control, cornerRadius: 12),
            ]),
            .hStack([
                .textField(\.draft, placeholder: "Add a task…") { $0.addDraft() }.startsFocused(),
                .button("Add") { $0.addDraft() }.enable(\.canAdd),
            ]),
            .list(row, \.self).scrolling(),
            .text("Nothing left to do!", color: \.success).show(\.isAllDone),
            .hStack([
                .text(\.clearQuestion),
                .hSpacer(),
                .button("Cancel", look: .secondary) { $0.isConfirming = false },
                .button("Delete") { $0.clearDone() },
            ]).show(\.isAskingToClear),
            .hDivider(),
            .hStack([
                .toggle(\.saved.hideDone, look: SwitchLook()),
                .text("Hide finished"),
                .hSpacer(),
                .button("Clear finished", look: .secondary) { $0.isConfirming = true }.enable(\.canClear),
            ]),
            .hStack([
                .toggle(\.saved.darkMode, look: SwitchLook()),
                .text("Dark").padding(EdgeInsets(right: 16)),
                .text("Zoom"),
                .slider(\.saved.zoom, in: 0.75...1.5, step: 0.05),
                .text(\.zoomPercent),
            ]),
        ]).padding(20))
        layout.show(in: context)
    }

    func update(_ time: FrameTime) {
        let scale = context.displayScale * layout.model.saved.zoom
        layout.arrange(in: Rect(x: 0, y: 0, width: Double(context.width) / scale, height: Double(context.height) / scale), scale: scale)
    }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: layout.model.theme.background) { _ in }
    }
}
