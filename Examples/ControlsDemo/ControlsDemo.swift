import Jynx
import JynxUI
import Observation

@Observable @MainActor
final class DemoModel {
    var isOn = false
    var size = 1
    var counter = Counter(name: "A")
    var previousCounter: Counter?

    func reset() {
        isOn = false
        size = 1
    }

    func nextCounter() {
        previousCounter = counter
        counter = Counter(name: counter.name == "A" ? "B" : "A")
    }
}

/// What the UI shows, worked out from the state.
extension DemoModel {
    var canChooseSize: Bool { isOn }
    var canReset: Bool { isOn || size != 1 }
    var isLarge: Bool { isOn && size == 2 }
    var status: String {
        guard isOn else { return "The lamp is off. Switch it on to choose a size." }
        return ["Small.", "Medium: this text comes from the model.",
                "Large: this text comes from the model, and when it needs another line, whatever is under it moves down to make room."][size]
    }
}

/// A model of its own, for a part of the UI.
@Observable @MainActor
final class Counter {
    let name: String
    var count = 0
    init(name: String) { self.name = name }
}

extension Counter {
    var label: String { "\(name): \(count)" }
    var canDecrease: Bool { count > 0 }
}

/// Another graphical style for the same control, defined by the app.
struct LampLook: BooleanLook {
    var kind: StyleTag { .lamp }

    func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let x = bounds.width / 2, y = bounds.height / 2, lamp = state.style[LampStyle.self]
        if isOn { canvas.fillCircle(x: x, y: y, radius: x, color: state.dimmed(lamp.on.opacity(0.35))) }
        canvas.fillCircle(x: x, y: y, radius: x * 0.7, color: state.shaded(isOn ? lamp.on : lamp.off))
    }
}

/// Its colours, for the style sheet.
struct LampStyle: StyleValues {
    var on = Color(hex: 0xFFC83D)
    var off: Color
    init(_ theme: Theme) { off = theme.control }
}

extension StyleTag {
    static let page = StyleTag("page")
    static let title = StyleTag("title")
    static let note = StyleTag("note")
    static let warning = StyleTag("warning")
    static let controls = StyleTag("controls")
    static let lamp = StyleTag("lamp")
}

extension StyleSheet {
    static func app(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(theme)
        sheet.add(.page) { $0.padding = EdgeInsets(all: 20); $0.gap.height = 16 }
        sheet.add(.title) { $0.text.size = 20 }
        sheet.add(.note) { $0.padding = EdgeInsets(all: 12); $0.fill = theme.surface; $0.cornerRadius = 8 }
        sheet.add(.warning) { $0.text.color = Color(hex: 0xFFC83D) }
        sheet.add(.controls) { $0.gap.width = 12 }
        sheet.add(.lamp) { $0.minSize = Size(width: 40, height: 40) }
        return sheet
    }
}

/// A UI described in one expression: text from the model, a toggle in two styles bound to the
/// same value, a choice, a button, and a note that is only there sometimes.
/// The counter is a layout for its own type of model, used for two of them: the second is only
/// there once there is a previous counter. Laid out again when the window's size, the text, or the note's presence changes.
@main
struct ControlsDemo: App {
    static let config = AppConfig(title: "Controls", width: 420, height: 300, frames: .onDemand)

    let context: AppContext
    let layout: Layout<DemoModel>

    init(context: AppContext) {
        self.context = context
        let counter: UIElement<Counter> = .hStack([
            .button("-") { $0.count -= 1 }.enable(\.canDecrease),
            .text(\.label),
            .button("+") { $0.count += 1 },
        ])
        layout = Layout(DemoModel(), style: .app(.dark), .vStack(.page, [
            .hStack([.text("Layouts in layouts", .title), .hSpacer(), .layout(counter, \.counter)]),
            .text(\.status, .note),
            .text("Extra large isn't available yet.", .warning).show(\.isLarge),
            .hStack(.controls, [
                .toggle(\.isOn),
                .toggle(\.isOn, look: LampLook()),
                .hSpacer(),
                .choice([("Small", 0), ("Medium", 1), ("Large", 2)], selection: \.size).enable(\.canChooseSize),
            ]),
            .hStack([
                .button("Reset") { $0.reset() }.enable(\.canReset),
                .button("Next counter") { $0.nextCounter() },
                .hSpacer(),
                .layout(counter, \.previousCounter),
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
