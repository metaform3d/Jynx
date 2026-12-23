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
    func draw(isOn: Bool, isPressed: Bool, isEnabled: Bool, in bounds: Rect, on canvas: Canvas) {
        let x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2
        let radius = min(bounds.width, bounds.height) / 2 - 6
        if isOn { canvas.fillCircle(x: x, y: y, radius: radius + 6, color: Color(hex: 0xFFC83D, alpha: 0.35)) }
        let color = Color(hex: isOn ? 0xFFC83D : 0x4B5563)
        canvas.fillCircle(x: x, y: y, radius: radius, color: color.mixed(with: .black, isPressed ? 0.2 : 0))
    }
}

/// A UI described in one expression: text from the model, a toggle in two styles bound to the
/// same value, a custom control (`choice`), a button, and a note that is only there sometimes.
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
        layout = Layout(DemoModel(), .vStack(gap: 16, [
            .hStack([.text("Layouts in layouts", size: 20), .hSpacer(), .layout(counter, \.counter)]),
            .text(\.status)
                .padding(12)
                .background(Color(hex: 0x374151), cornerRadius: 8),
            .text("Extra large isn't available yet.", color: Color(hex: 0xFFC83D)).show(\.isLarge),
            .hStack(gap: 12, [
                .toggle(\.isOn),
                .toggle(\.isOn, look: LampLook(), size: 40),
                .hSpacer(),
                .choice(["Small", "Medium", "Large"], selection: \.size).enable(\.canChooseSize),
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
        frame.renderPass(clear: Color(hex: 0x1F2937)) { _ in }
    }
}
