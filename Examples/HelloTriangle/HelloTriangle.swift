import Jynx

/// A spinning triangle: vertex buffer + uniform buffer + a WGSL shader (triangle.wgsl),
/// running unchanged on Linux (SDL3 + wgpu-native) and in the browser (WebGPU or WebGL2).
@main
struct HelloTriangle: App {
    static let config = AppConfig(title: "Hello Triangle", width: 800, height: 600, frames: .continuous)

    let pipeline: RenderPipeline
    let vertices: GPUBuffer
    let uniforms: GPUBuffer
    let bindGroup: BindGroup
    var angle: Float = 0

    init(context: AppContext) {
        let gpu = context.gpu
        let shader = gpu.makeShaderModule(.triangle, label: "triangle")
        pipeline = gpu.makeRenderPipeline(RenderPipelineDescriptor(
            label: "triangle",
            module: shader,
            vertexBuffers: [
                VertexBufferLayout(stride: 5 * 4, attributes: [
                    VertexAttribute(format: .float32x2, offset: 0, location: 0),  // position
                    VertexAttribute(format: .float32x3, offset: 8, location: 1),  // color
                ]),
            ],
            colorFormat: gpu.surfaceFormat
        ))
        vertices = gpu.makeBuffer(contents: [Float](arrayLiteral:
             0.00,  0.60,   1.0, 0.3, 0.3,
            -0.52, -0.30,   0.3, 1.0, 0.3,
             0.52, -0.30,   0.3, 0.5, 1.0
        ), usage: .vertex, label: "triangle vertices")
        uniforms = gpu.makeBuffer(size: 16, usage: [.uniform, .copyDst], label: "uniforms")
        bindGroup = gpu.makeBindGroup(pipeline: pipeline, group: 0, entries: [.buffer(0, uniforms)])
    }

    mutating func update(_ time: FrameTime) {
        angle += Float(time.delta)
    }

    func draw(_ frame: GPUFrame) {
        let aspect = Float(frame.width) / Float(max(frame.height, 1))
        frame.gpu.write([angle, aspect, 0, 0], to: uniforms)
        frame.renderPass(clear: Color(r: 0.08, g: 0.08, b: 0.10)) { pass in
            pass.setPipeline(pipeline)
            pass.setBindGroup(0, bindGroup)
            pass.setVertexBuffer(0, vertices)
            pass.draw(vertexCount: 3)
        }
    }
}
