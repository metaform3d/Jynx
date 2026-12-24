import Jynx
import JynxUI2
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

/// Another style for the same control, defined by the app.
struct LampLook: BooleanLook {
    var size: Size { Size(width: 40, height: 40) }

    func draw(isOn: Bool, _ state: ControlState, in bounds: Rect, on canvas: SharedCanvas) {
        let x = bounds.width / 2, y = bounds.height / 2
        if isOn { canvas.fillCircle(x: x, y: y, radius: 20, color: state.theme.lamp.opacity(0.35)) }
        canvas.fillCircle(x: x, y: y, radius: 14, color: state.shaded(isOn ? state.theme.lamp : state.theme.control))
    }
}

/// A colour of the app's own.
extension Theme {
    var lamp: Color { Color(hex: 0xFFC83D) }
}

/// A UI described in one expression: text from the model, a toggle in two styles bound to the
/// same value, a choice, a button, and a note that is only there sometimes.
/// The counter is a layout for its own type of model, used for two of them: the second is only
/// there once there is a previous counter. Laid out again when the window's size, the text, or the note's presence changes.
@main
struct UI2Demo: App {
    static let config = AppConfig(title: "JynxUI2", width: 420, height: 300, frames: .onDemand)

    let context: AppContext
    let layout: Layout<DemoModel>

    init(context: AppContext) {
        self.context = context
        let counter: UIElement<Counter> = .hStack([
            .button("-") { $0.count -= 1 }.enable(\.canDecrease),
            .text(\.label),
            .button("+") { $0.count += 1 },
        ])
        layout = Layout(DemoModel(), theme: .dark, .vStack(gap: 16, [
            .hStack([.text("Layouts in layouts", size: 20), .hSpacer(), .layout(counter, \.counter)]),
            .text(\.status)
                .padding(12)
                .background(\.surface, cornerRadius: 8),
            .text("Extra large isn't available yet.", color: \.lamp).show(\.isLarge),
            .hStack(gap: 12, [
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
        ]).padding(20))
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
