import Jynx
import Observation

/// App state. `draw` reads `count`, so changing it redraws the window: no manual invalidation.
@Observable @MainActor
final class CounterModel {
    var count = 0
}

/// On-demand frames: nothing is drawn until something changes.
/// - Click: add a square. Right-click: remove one. Backspace: clear.
/// - Space: a short pulse animation (frames run only while it plays).
/// - At start, a background task adds three squares, one per second (async state changes).
@main
struct ClickCounter: App {
    static let config = AppConfig(title: "Click Counter", width: 800, height: 600, frames: .onDemand)
    static let maxSquares = 200

    let gpu: GPUContext
    let frames: FrameScheduler
    let model = CounterModel()
    let pipeline: RenderPipeline
    let quad: GPUBuffer
    let instances: GPUBuffer
    let uniforms: GPUBuffer
    let bindGroup: BindGroup
    var pulse: (token: AnimationToken, start: Double?)?
    var pulseAmount: Float = 0

    init(context: AppContext) {
        gpu = context.gpu
        frames = context.frames
        pipeline = gpu.makeRenderPipeline(RenderPipelineDescriptor(
            label: "squares",
            module: gpu.makeShaderModule(.squares, label: "squares"),
            vertexBuffers: [
                VertexBufferLayout(stride: 2 * 4, attributes: [
                    VertexAttribute(format: .float32x2, offset: 0, location: 0),  // corner
                ]),
                VertexBufferLayout(stride: 5 * 4, stepMode: .instance, attributes: [
                    VertexAttribute(format: .float32x2, offset: 0, location: 1),  // center
                    VertexAttribute(format: .float32x3, offset: 8, location: 2),  // color
                ]),
            ],
            colorFormat: gpu.surfaceFormat
        ))
        quad = gpu.makeBuffer(contents: [Float](arrayLiteral:
            -0.5, -0.5,  0.5, -0.5,  0.5, 0.5,
            -0.5, -0.5,  0.5, 0.5,  -0.5, 0.5
        ), usage: .vertex, label: "quad")
        instances = gpu.makeBuffer(size: Self.maxSquares * 5 * 4, usage: [.vertex, .copyDst], label: "squares")
        uniforms = gpu.makeBuffer(size: 16, usage: [.uniform, .copyDst], label: "uniforms")
        bindGroup = gpu.makeBindGroup(pipeline: pipeline, group: 0, entries: [.buffer(0, uniforms)])

        let model = self.model
        Task {
            for _ in 0..<3 {
                try? await Task.sleep(for: .seconds(1))
                model.count += 1
            }
        }
    }

    mutating func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown(let pointer) where pointer.button == .primary:
            model.count = min(model.count + 1, Self.maxSquares)
        case .pointerDown(let pointer) where pointer.button == .secondary:
            model.count = max(model.count - 1, 0)
        case .keyDown(.backspace, _):
            model.count = 0
        case .keyDown(.space, _) where pulse == nil:
            pulse = (frames.beginAnimation(), nil)
        default:
            return false
        }
        return true
    }

    mutating func update(_ time: FrameTime) {
        guard let (token, start) = pulse else { return }
        guard let start else {
            pulse = (token, time.elapsed)  // first frame of the animation
            return
        }
        let progress = (time.elapsed - start) / 0.6
        if progress >= 1 {
            token.end()
            pulse = nil
            pulseAmount = 0
        } else {
            pulseAmount = Float(sin(progress * .pi))
        }
    }

    func draw(_ frame: GPUFrame) {
        let count = model.count
        let width = Double(frame.width), height = Double(frame.height)
        let columns = 10
        let cell = min(width, height) / 12
        var data: [Float] = []
        data.reserveCapacity(count * 5)
        for i in 0..<count {
            let x = cell * (1 + Double(i % columns)), y = cell * (1 + Double(i / columns))
            let hue = Double(i % 12) / 12
            data += [Float(x / width * 2 - 1), Float(1 - y / height * 2)] + Self.color(hue: hue)
        }
        if !data.isEmpty { gpu.write(data, to: instances) }
        let halfSize = 0.4 * cell
        gpu.write([Float(halfSize / width * 2), Float(halfSize / height * 2), pulseAmount, 0], to: uniforms)

        frame.renderPass(clear: Color(r: 0.08, g: 0.08, b: 0.10)) { pass in
            guard count > 0 else { return }
            pass.setPipeline(pipeline)
            pass.setBindGroup(0, bindGroup)
            pass.setVertexBuffer(0, quad)
            pass.setVertexBuffer(1, instances)
            pass.draw(vertexCount: 6, instanceCount: count)
        }
    }

    /// A simple bright hue wheel.
    static func color(hue: Double) -> [Float] {
        let r = 0.5 + 0.5 * cos(hue * 2 * .pi)
        let g = 0.5 + 0.5 * cos((hue - 1.0 / 3) * 2 * .pi)
        let b = 0.5 + 0.5 * cos((hue - 2.0 / 3) * 2 * .pi)
        return [Float(r), Float(g), Float(b)]
    }
}
