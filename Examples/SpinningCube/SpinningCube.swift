import Jynx

/// Continuous frames: a cube spinning every display refresh, with a depth buffer,
/// an index buffer and back-face culling, plus a Jynx2D text overlay showing the frame rate.
@main
struct SpinningCube: App {
    static let config = AppConfig(title: "Spinning Cube", width: 800, height: 600, frames: .continuous)

    let gpu: GPUContext
    let pipeline: RenderPipeline
    let vertices: GPUBuffer
    let indices: GPUBuffer
    let indexCount: Int
    let uniforms: GPUBuffer
    let bindGroup: BindGroup
    let overlay: Canvas
    var angle: Float = 0
    /// Smoothed frames per second.
    var fps = 0.0

    init(context: AppContext) {
        gpu = context.gpu
        let (vertexData, indexData) = Self.cubeMesh()
        indexCount = indexData.count
        pipeline = gpu.makeRenderPipeline(RenderPipelineDescriptor(
            label: "cube",
            module: gpu.makeShaderModule(.cube, label: "cube"),
            vertexBuffers: [
                VertexBufferLayout(stride: 6 * 4, attributes: [
                    VertexAttribute(format: .float32x3, offset: 0, location: 0),   // position
                    VertexAttribute(format: .float32x3, offset: 12, location: 1),  // color
                ]),
            ],
            colorFormat: gpu.surfaceFormat,
            cullMode: .back,
            depth: DepthState(compare: .less)
        ))
        vertices = gpu.makeBuffer(contents: vertexData, usage: .vertex, label: "cube vertices")
        indices = gpu.makeBuffer(contents: indexData, usage: .index, label: "cube indices")
        uniforms = gpu.makeBuffer(size: MemoryLayout<Mat4>.size, usage: [.uniform, .copyDst], label: "mvp")
        bindGroup = gpu.makeBindGroup(pipeline: pipeline, group: 0, entries: [.buffer(0, uniforms)])
        overlay = Canvas(gpu: gpu)
    }

    mutating func update(_ time: FrameTime) {
        angle += Float(time.delta)
        if time.delta > 0 { fps = fps == 0 ? 1 / time.delta : fps * 0.95 + 0.05 / time.delta }
    }

    func draw(_ frame: GPUFrame) {
        let aspect = Float(frame.width) / Float(max(frame.height, 1))
        let projection = Mat4.perspective(fovY: 0.8, aspect: aspect, near: 0.1, far: 100)
        let view = Mat4.lookAt(eye: Vec3(0, 1.6, 4), target: Vec3(0, 0, 0))
        let model = Mat4.rotation(angle: angle, axis: Vec3(0, 1, 0)) * Mat4.rotation(angle: angle * 0.6, axis: Vec3(1, 0, 0))
        gpu.write([projection * view * model], to: uniforms)

        frame.renderPass(clear: Color(r: 0.08, g: 0.08, b: 0.10), clearDepth: 1) { pass in
            pass.setPipeline(pipeline)
            pass.setBindGroup(0, bindGroup)
            pass.setVertexBuffer(0, vertices)
            pass.setIndexBuffer(indices, format: .uint16)
            pass.drawIndexed(indexCount: indexCount)

            // 2D on top, in the same pass (Canvas ignores the depth buffer).
            overlay.fillRoundedRect(x: 10, y: 10, width: 190, height: 30, radius: 8, color: Color.black.opacity(0.45))
            overlay.fillText("\(fps.formatted(decimals: 0)) fps · \(gpu.backendName)", x: 20, y: 25, size: 15,
                             color: .white, baseline: .middle)
            overlay.render(in: pass)
        }
    }

    /// 6 faces x 4 corners (position + face color), two counter-clockwise triangles per face.
    static func cubeMesh() -> (vertices: [Float], indices: [UInt16]) {
        // (normal, u, v) with u x v = normal, so corners go counter-clockwise seen from outside.
        let faces: [(Vec3, Vec3, Vec3, Vec3)] = [
            (Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(0.95, 0.35, 0.35)),
            (Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 1, 0), Vec3(0.35, 0.85, 0.85)),
            (Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0.40, 0.90, 0.40)),
            (Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1), Vec3(0.90, 0.40, 0.90)),
            (Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0.40, 0.55, 1.00)),
            (Vec3(0, 0, -1), Vec3(0, 1, 0), Vec3(1, 0, 0), Vec3(0.95, 0.85, 0.35)),
        ]
        var vertices: [Float] = []
        var indices: [UInt16] = []
        for (face, (normal, u, v, color)) in faces.enumerated() {
            for corner in [normal - u - v, normal + u - v, normal + u + v, normal - u + v] {
                vertices += [corner.x * 0.8, corner.y * 0.8, corner.z * 0.8, color.x, color.y, color.z]
            }
            let base = UInt16(face * 4)
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        return (vertices, indices)
    }
}
