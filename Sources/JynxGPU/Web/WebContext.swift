// Browser GPU API. Uses WebGPU when the browser offers it, otherwise WebGL2.
// The two implementations are WebGPUDevice.swift and WebGL2Device.swift.
#if os(WASI)
import JavaScriptKit
import JynxCore

/// Which browser graphics API to use.
public enum WebGraphicsPreference: Sendable {
    /// WebGPU if available, otherwise WebGL2.
    case automatic
    case webgpu
    case webgl2
}

// MARK: - Resources

public final class ShaderModule {
    let source: ShaderSource
    let label: String
    /// The compiled module on WebGPU. WebGL2 compiles per pipeline, from `source.glsl`.
    let webgpu: JSObject?

    init(source: ShaderSource, label: String, webgpu: JSObject?) {
        self.source = source; self.label = label; self.webgpu = webgpu
    }
}

public final class GPUBuffer {
    /// GPUBuffer (WebGPU) or WebGLBuffer (WebGL2).
    let raw: JSObject
    public let size: Int
    let usage: BufferUsage
    /// The WebGL2 context, when the buffer belongs to one.
    let gl: JSObject?

    init(raw: JSObject, size: Int, usage: BufferUsage, gl: JSObject?) {
        self.raw = raw; self.size = size; self.usage = usage; self.gl = gl
    }

    deinit {
        if let gl { _ = gl.deleteBuffer!(raw) } else { _ = raw.destroy!() }
    }
}

/// A sampled texture: RGBA8 (`.rgba8Unorm`) for images and glyph atlases, or the colour of a `RenderTarget`.
public final class GPUTexture {
    /// GPUTexture (WebGPU) or WebGLTexture (WebGL2).
    let raw: JSObject
    /// The texture's view, on WebGPU.
    let view: JSObject?
    public let width: Int
    public let height: Int
    let gl: JSObject?
    /// Rows are stored bottom-up, so sample with v flipped. True for WebGL2 render targets:
    /// OpenGL's framebuffer origin is the bottom left.
    public let isFlipped: Bool

    init(raw: JSObject, view: JSObject?, width: Int, height: Int, gl: JSObject?, isFlipped: Bool = false) {
        self.raw = raw; self.view = view; self.width = width; self.height = height; self.gl = gl
        self.isFlipped = isFlipped
    }

    deinit {
        if let gl { _ = gl.deleteTexture!(raw) } else { _ = raw.destroy!() }
    }
}

/// An offscreen image to draw into, with `frame.offscreen(target)`, and then sample as
/// `color` (in `Canvas.drawImage`, for example). Its format is `GPUContext.surfaceFormat`, so
/// pipelines made for the window draw into it too. Passes with `clearDepth` get a depth
/// buffer of its own. On WebGL2 `color.isFlipped` is true.
public final class RenderTarget {
    public let color: GPUTexture
    public var width: Int { color.width }
    public var height: Int { color.height }
    /// WebGL2: the framebuffer drawing into `color`, and its depth renderbuffer once needed.
    let framebuffer: JSObject?
    var depthRenderbuffer: JSObject?
    /// WebGPU: the depth texture, once needed.
    var depthTexture: (texture: JSObject, view: JSObject)?

    init(color: GPUTexture, framebuffer: JSObject?) {
        self.color = color; self.framebuffer = framebuffer
    }

    deinit {
        if let gl = color.gl {
            if let framebuffer { _ = gl.deleteFramebuffer!(framebuffer) }
            if let depthRenderbuffer { _ = gl.deleteRenderbuffer!(depthRenderbuffer) }
        }
        if let depthTexture { _ = depthTexture.texture.destroy!() }
    }
}

public final class Sampler {
    /// GPUSampler (WebGPU) or WebGLSampler (WebGL2).
    let raw: JSObject
    let gl: JSObject?

    init(raw: JSObject, gl: JSObject?) { self.raw = raw; self.gl = gl }

    deinit {
        if let gl { _ = gl.deleteSampler!(raw) }
    }
}

public final class RenderPipeline {
    /// GPURenderPipeline (WebGPU) or WebGLProgram (WebGL2).
    let raw: JSObject
    /// WebGL2 sets up vertex attributes and the primitive type from this at each draw.
    let descriptor: RenderPipelineDescriptor
    let gl: JSObject?
    /// WebGL2: texture unit for each texture binding, by `GPULimits.uniformSlot`.
    let textureUnits: [Int: Int]

    init(raw: JSObject, descriptor: RenderPipelineDescriptor, gl: JSObject?, textureUnits: [Int: Int] = [:]) {
        self.raw = raw; self.descriptor = descriptor; self.gl = gl; self.textureUnits = textureUnits
    }

    deinit {
        if let gl { _ = gl.deleteProgram!(raw) }
    }
}

public final class BindGroup {
    /// GPUBindGroup on WebGPU; nil on WebGL2, which binds `entries` itself.
    let raw: JSObject?
    let entries: [BindGroupEntry]

    init(raw: JSObject?, entries: [BindGroupEntry]) {
        self.raw = raw; self.entries = entries
    }
}

enum WebBackend {
    case webgpu(WebGPUDevice)
    case webgl2(WebGL2Device)
}

// MARK: - Context

/// The GPU plus the canvas it draws into.
public final class GPUContext {
    let backend: WebBackend
    public let canvas: JSObject

    /// Format of the canvas textures. Use it as a pipeline's `colorFormat`.
    public let surfaceFormat: TextureFormat
    /// Drawable size in pixels (the canvas's width/height attributes).
    public var width: Int { Int(canvas["width"].number ?? 0) }
    public var height: Int { Int(canvas["height"].number ?? 0) }
    /// Counts `beginFrame` calls. Writes made during one frame all land before its drawing.
    public private(set) var frameIndex = 0

    /// For logs: which graphics API is in use.
    public var backendName: String {
        switch backend {
        case .webgpu: return "WebGPU"
        case .webgl2: return "WebGL2"
        }
    }

    private init(backend: WebBackend, canvas: JSObject, surfaceFormat: TextureFormat) {
        self.backend = backend
        self.canvas = canvas
        self.surfaceFormat = surfaceFormat
    }

    nonisolated(nonsending) public static func create(
        canvas: JSObject, preference: WebGraphicsPreference = .automatic, preserveDrawingBuffer: Bool = false
    ) async throws -> GPUContext {
        var problems: [String] = []
        if preference != .webgl2 {
            do {
                let device = try await WebGPUDevice.create(canvas: canvas)
                return GPUContext(backend: .webgpu(device), canvas: canvas, surfaceFormat: device.format)
            } catch {
                if preference == .webgpu { throw error }
                problems.append("WebGPU: \(error)")
            }
        }
        do {
            let device = try WebGL2Device(canvas: canvas, preserveDrawingBuffer: preserveDrawingBuffer)
            return GPUContext(backend: .webgl2(device), canvas: canvas, surfaceFormat: .rgba8Unorm)
        } catch {
            problems.append("WebGL2: \(error)")
            throw GPUError.unavailable(problems.joined(separator: "\n"))
        }
    }

    /// Call when the drawable size changes. Sets the canvas's pixel size.
    public func resize(width: Int, height: Int) {
        guard width > 0, height > 0, width != self.width || height != self.height else { return }
        canvas["width"] = .number(Double(width))
        canvas["height"] = .number(Double(height))
    }

    // MARK: Resource creation

    public func makeShaderModule(_ source: ShaderSource, label: String = "") -> ShaderModule {
        switch backend {
        case .webgpu(let device):
            return ShaderModule(source: source, label: label, webgpu: device.makeShaderModule(wgsl: source.wgsl, label: label))
        case .webgl2:
            return ShaderModule(source: source, label: label, webgpu: nil)
        }
    }

    public func makeBuffer(size: Int, usage: BufferUsage, label: String = "") -> GPUBuffer {
        let size = (size + 3) & ~3  // WebGPU writes must be a multiple of 4 bytes
        switch backend {
        case .webgpu(let device):
            return GPUBuffer(raw: device.makeBuffer(size: size, usage: usage, label: label), size: size, usage: usage, gl: nil)
        case .webgl2(let device):
            return GPUBuffer(raw: device.makeBuffer(size: size, usage: usage), size: size, usage: usage, gl: device.gl)
        }
    }

    /// Copies `bytes` into `buffer` before the next submitted frame.
    public func write(bytes: UnsafeRawBufferPointer, to buffer: GPUBuffer, offset: Int = 0) {
        precondition(offset + bytes.count <= buffer.size, "write past the end of the buffer")
        let array = JSTypedArray<UInt8>(buffer: bytes.assumingMemoryBound(to: UInt8.self))
        switch backend {
        case .webgpu(let device): device.write(array, to: buffer.raw, offset: offset)
        case .webgl2(let device): device.write(array, to: buffer, offset: offset)
        }
    }

    /// An `.rgba8Unorm` texture to sample in shaders. Fill it with `write(pixels:to:region:)`.
    public func makeTexture(width: Int, height: Int, label: String = "") -> GPUTexture {
        switch backend {
        case .webgpu(let device):
            let raw = device.makeTexture(width: width, height: height, label: label)
            return GPUTexture(raw: raw, view: raw.createView!().object!, width: width, height: height, gl: nil)
        case .webgl2(let device):
            return GPUTexture(raw: device.makeTexture(width: width, height: height), view: nil, width: width, height: height, gl: device.gl)
        }
    }

    /// An offscreen target of `width` x `height` pixels in the window's format.
    public func makeRenderTarget(width: Int, height: Int, label: String = "") -> RenderTarget {
        let width = max(1, width), height = max(1, height)
        switch backend {
        case .webgpu(let device):
            let raw = device.makeRenderTexture(width: width, height: height, label: label)
            let color = GPUTexture(raw: raw, view: raw.createView!().object!, width: width, height: height, gl: nil)
            return RenderTarget(color: color, framebuffer: nil)
        case .webgl2(let device):
            let (texture, framebuffer) = device.makeRenderTarget(width: width, height: height)
            let color = GPUTexture(raw: texture, view: nil, width: width, height: height, gl: device.gl, isFlipped: true)
            return RenderTarget(color: color, framebuffer: framebuffer)
        }
    }

    func write(pixelBytes: UnsafeRawBufferPointer, to texture: GPUTexture, region: PixelRect) {
        let array = JSTypedArray<UInt8>(buffer: UnsafeBufferPointer(
            start: pixelBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), count: region.width * region.height * 4))
        switch backend {
        case .webgpu(let device): device.write(array, to: texture.raw, region: region)
        case .webgl2(let device): device.write(array, to: texture.raw, region: region)
        }
    }

    public func makeSampler(_ descriptor: SamplerDescriptor = SamplerDescriptor()) -> Sampler {
        switch backend {
        case .webgpu(let device): return Sampler(raw: device.makeSampler(descriptor), gl: nil)
        case .webgl2(let device): return Sampler(raw: device.makeSampler(descriptor), gl: device.gl)
        }
    }

    public func makeRenderPipeline(_ descriptor: RenderPipelineDescriptor) -> RenderPipeline {
        switch backend {
        case .webgpu(let device):
            return RenderPipeline(raw: device.makeRenderPipeline(descriptor), descriptor: descriptor, gl: nil)
        case .webgl2(let device):
            let (program, textureUnits) = device.makeProgram(descriptor)
            return RenderPipeline(raw: program, descriptor: descriptor, gl: device.gl, textureUnits: textureUnits)
        }
    }

    /// Binds resources to `group` of a pipeline whose layout came from its shader.
    public func makeBindGroup(pipeline: RenderPipeline, group: Int, entries: [BindGroupEntry]) -> BindGroup {
        for e in entries { _ = GPULimits.uniformSlot(group: group, binding: e.binding) }
        switch backend {
        case .webgpu(let device):
            return BindGroup(raw: device.makeBindGroup(pipeline: pipeline.raw, group: group, entries: entries), entries: entries)
        case .webgl2:
            return BindGroup(raw: nil, entries: entries)
        }
    }

    // MARK: Frames

    public func beginFrame() -> GPUFrame? {
        guard width > 0, height > 0 else { return nil }
        frameIndex += 1
        switch backend {
        case .webgpu(let device):
            guard let (view, encoder) = device.beginFrame() else { return nil }
            return GPUFrame(gpu: self, kind: .webgpu(view: view, encoder: encoder), width: width, height: height)
        case .webgl2(let device):
            device.beginFrame(width: width, height: height)
            return GPUFrame(gpu: self, kind: .webgl2(device), width: width, height: height)
        }
    }

    /// Submits the frame's commands; the browser shows the canvas when control returns to it.
    public func endFrame(_ frame: GPUFrame) {
        if case .webgpu(let device) = backend, case .webgpu(_, let encoder) = frame.kind {
            device.submit(encoder)
        }
    }
}

// MARK: - Frame and render pass

/// One frame's drawing into the canvas, or into a `RenderTarget` (`offscreen(_:)`).
public final class GPUFrame {
    enum Kind {
        case webgpu(view: JSObject, encoder: JSObject)
        case webgl2(WebGL2Device)
    }

    public let gpu: GPUContext
    let kind: Kind
    /// Size of the frame's target in pixels: the canvas, or the render target.
    public let width: Int
    public let height: Int
    private let target: RenderTarget?
    /// Whether a render pass has drawn into the target yet this frame.
    public private(set) var hasContent = false
    /// Limits the drawing of every render pass begun from now on to this rect: scissor rects
    /// set inside a pass are cut to it too. Clears (`renderPass(clear:)`) still fill the whole
    /// target. Layers that set `Layer.clipsToRect` are drawn with this set to their rect.
    /// Offscreen frames don't inherit it.
    public var clipRect: PixelRect?

    init(gpu: GPUContext, kind: Kind, width: Int, height: Int, target: RenderTarget? = nil) {
        self.gpu = gpu; self.kind = kind; self.width = width; self.height = height; self.target = target
    }

    /// A frame drawing into `target`, recorded as part of this one (before whatever this
    /// frame draws next). Don't call it inside a render pass.
    public func offscreen(_ target: RenderTarget) -> GPUFrame {
        let offscreenKind: Kind
        switch kind {
        case .webgpu(_, let encoder): offscreenKind = .webgpu(view: target.color.view!, encoder: encoder)
        case .webgl2(let device): offscreenKind = .webgl2(device)
        }
        return GPUFrame(gpu: gpu, kind: offscreenKind, width: target.width, height: target.height, target: target)
    }

    /// Records a render pass, then runs `body`. `clear` fills the target with a colour first;
    /// nil keeps what earlier passes drew this frame (transparent black if none has).
    /// Pass `clearDepth` (usually 1) to give the pass a depth buffer, for pipelines with `depth`.
    public func renderPass(clear: Color? = nil, clearDepth: Double? = nil, _ body: (RenderPass) -> Void) {
        let clearColor = clear ?? (hasContent ? nil : Color(r: 0, g: 0, b: 0, a: 0))
        hasContent = true
        switch kind {
        case .webgpu(let view, let encoder):
            guard case .webgpu(let device) = gpu.backend else { return }
            var depthView: JSObject?
            if clearDepth != nil {
                if let target {
                    if target.depthTexture == nil { target.depthTexture = device.makeDepthTexture(width: width, height: height) }
                    depthView = target.depthTexture!.view
                } else {
                    depthView = device.depthView(width: width, height: height)
                }
            }
            let pass = WebGPUDevice.beginRenderPass(encoder: encoder, view: view, clear: clearColor, depthView: depthView, clearDepth: clearDepth ?? 1)
            body(begin(RenderPass(kind: .webgpu(pass), width: width, height: height, hasDepth: clearDepth != nil, clipRect: clipRect)))
            _ = pass.end!()
        case .webgl2(let device):
            if let target, clearDepth != nil, target.depthRenderbuffer == nil {
                target.depthRenderbuffer = device.attachDepth(to: target.framebuffer!, width: width, height: height)
            }
            let pass = device.beginRenderPass(framebuffer: target?.framebuffer, width: width, height: height,
                                              clear: clearColor, clearDepth: clearDepth)
            body(begin(RenderPass(kind: .webgl2(pass), width: width, height: height, hasDepth: clearDepth != nil, clipRect: clipRect)))
        }
    }

    /// Applies the clip to a pass that just began (after its clear).
    private func begin(_ pass: RenderPass) -> RenderPass {
        if let clipRect { pass.setScissorRect(clipRect) }
        return pass
    }
}

public struct RenderPass {
    enum Kind {
        case webgpu(JSObject)
        case webgl2(WebGL2Pass)
    }

    let kind: Kind
    /// Size of the pass's target in pixels.
    public let width: Int
    public let height: Int
    /// Whether the pass has a depth buffer (it was begun with `clearDepth`).
    public let hasDepth: Bool
    /// Drawing is limited to this (the frame's `clipRect` when the pass began), whatever
    /// `setScissorRect` asks for.
    public let clipRect: PixelRect?

    /// Limits drawing to `rect` (cut to `clipRect` and the target) until the pass ends or it is set again.
    public func setScissorRect(_ rect: PixelRect) {
        let r = (clipRect.map { rect.intersection($0) } ?? rect).clamped(width: width, height: height)
        switch kind {
        case .webgpu(let pass): _ = pass.setScissorRect!(r.x, r.y, r.width, r.height)
        case .webgl2(let pass): pass.setScissorRect(r, targetHeight: height)
        }
    }

    public func setPipeline(_ pipeline: RenderPipeline) {
        switch kind {
        case .webgpu(let pass): _ = pass.setPipeline!(pipeline.raw)
        case .webgl2(let pass): pass.setPipeline(pipeline)
        }
    }

    public func setBindGroup(_ index: Int, _ group: BindGroup) {
        switch kind {
        case .webgpu(let pass): _ = pass.setBindGroup!(index, group.raw!)
        case .webgl2(let pass): pass.setBindGroup(index, group)
        }
    }

    /// Vertices are read from `offset` bytes into `buffer`.
    public func setVertexBuffer(_ slot: Int, _ buffer: GPUBuffer, offset: Int = 0) {
        switch kind {
        case .webgpu(let pass): _ = pass.setVertexBuffer!(slot, buffer.raw, offset)
        case .webgl2(let pass): pass.vertexBuffers[slot] = (buffer, offset)
        }
    }

    public func setIndexBuffer(_ buffer: GPUBuffer, format: IndexFormat) {
        switch kind {
        case .webgpu(let pass): _ = pass.setIndexBuffer!(buffer.raw, format.js)
        case .webgl2(let pass): pass.indexBuffer = (buffer, format)
        }
    }

    public func draw(vertexCount: Int, instanceCount: Int = 1, firstVertex: Int = 0, firstInstance: Int = 0) {
        precondition(firstInstance == 0, "firstInstance must be 0 (WebGL2 can't do otherwise)")
        switch kind {
        case .webgpu(let pass):
            _ = pass.draw!(vertexCount, instanceCount, firstVertex, firstInstance)
        case .webgl2(let pass):
            pass.draw(vertexCount: vertexCount, instanceCount: instanceCount, firstVertex: firstVertex)
        }
    }

    public func drawIndexed(indexCount: Int, instanceCount: Int = 1, firstIndex: Int = 0) {
        switch kind {
        case .webgpu(let pass):
            _ = pass.drawIndexed!(indexCount, instanceCount, firstIndex)
        case .webgl2(let pass):
            pass.drawIndexed(indexCount: indexCount, instanceCount: instanceCount, firstIndex: firstIndex)
        }
    }
}
#endif
