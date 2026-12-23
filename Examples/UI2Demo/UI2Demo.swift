import Jynx
import JynxUI2
import Observation

@Observable @MainActor
final class DemoModel {
    var isOn = false
}

/// Another style for the same control, defined by the app.
struct LampLook: BooleanLook {
    func draw(isOn: Bool, isPressed: Bool, in bounds: Rect, on canvas: Canvas) {
        let x = bounds.x + bounds.width / 2, y = bounds.y + bounds.height / 2
        let radius = min(bounds.width, bounds.height) / 2 - 6
        if isOn { canvas.fillCircle(x: x, y: y, radius: radius + 6, color: Color(hex: 0xFFC83D, alpha: 0.35)) }
        let color = Color(hex: isOn ? 0xFFC83D : 0x4B5563)
        canvas.fillCircle(x: x, y: y, radius: radius, color: color.mixed(with: .black, isPressed ? 0.2 : 0))
    }
}

/// Two boolean controls bound to the same value, in different styles: clicking either changes
/// both. They are placed by hand, since there is no layout yet.
@main
struct UI2Demo: App {
    static let config = AppConfig(title: "JynxUI2", width: 320, height: 200, frames: .onDemand)

    init(context: AppContext) {
        let model = DemoModel()
        let canvas = Canvas(gpu: context.gpu)
        let s = context.displayScale

        func add(_ look: any BooleanLook, x: Double) {
            context.addLayer(BooleanControl(Binding(model, \.isOn), look: look, canvas: canvas, placement: LayerPlacement(
                size: .fixed(width: 64 * s, height: 64 * s), pin: .middleCenter,
                offset: LayerOffset(x: x * s, y: 0), scale: 1 / s)))
        }
        add(CheckboxLook(), x: -60)
        add(LampLook(), x: 60)
    }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: Color(hex: 0x1F2937)) { _ in }
    }
}
