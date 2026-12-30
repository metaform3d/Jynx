import Jynx
import JynxUI

/// JynxUI tour: a to-do list with a text field, buttons, checkboxes, switches, a slider, a
/// scrolling list that can be edited, custom drawing, and light and dark themes. The layout is
/// one expression; what it shows and does is in the model (TodoModel.swift), and what it looks
/// like is in the style sheet (Style.swift). Frames are drawn
/// only when something changes. The list and settings are saved between runs (`Persistent`).
@main
struct UIDemo: App {
    static let config = AppConfig(title: "Jynx UI", width: 560, height: 680, frames: .onDemand)

    let context: AppContext
    let layout: Layout<TodoModel>

    init(context: AppContext) {
        self.context = context

        let row: UIElement<TodoItem> = .hStack(.task, [
            .toggle(\.done),
            .text(\.title).tag(.done, when: \.done),
            .hSpacer(),
        ])

        layout = Layout(TodoModel(), style: \.sheet, .vStack(.page, [
            .hStack([
                .text("Things to do", .heading),
                .hSpacer(),
                .progressRing(\.progress),
                .text(\.count, .badge),
            ]),
            .hStack([
                .textField(\.draft, placeholder: "Add a task…") { $0.addDraft() }.startsFocused(),
                .button("Add") { $0.addDraft() }.enable(\.canAdd),
            ]),
            .list(row, \.self).scrolling(),
            .text("Nothing left to do!", .success).show(\.isAllDone),
            .hStack([
                .text(\.clearQuestion),
                .hSpacer(),
                .button("Cancel", .secondary) { $0.isConfirming = false },
                .button("Delete") { $0.clearDone() },
            ]).show(\.isAskingToClear),
            .hDivider(),
            .hStack([
                .toggle(\.saved.hideDone, look: .switch),
                .text("Hide finished"),
                .hSpacer(),
                .button(\.storageTitle, .secondary) { context.showUserStoreDialog($0.userStore, theme: $0.theme) }.show(\.hasServices),
                .button("Clear finished", .secondary) { $0.isConfirming = true }.enable(\.canClear),
            ]),
            .hStack(.settings, [
                .hStack([.toggle(\.saved.darkMode, look: .switch), .text("Dark")]),
                .hStack([.text("Zoom"), .slider(\.saved.zoom, in: 0.75...1.5, step: 0.05), .text(\.zoomPercent)]),
            ]),
        ]))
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
