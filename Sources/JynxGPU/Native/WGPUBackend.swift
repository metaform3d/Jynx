// Native GPU backend: wgpu-native (WebGPU's C API on top of Vulkan).
#if os(Linux)
import CWGPU
import JynxCore

// MARK: - Resources

public final class ShaderModule {
    let raw: WGPUShaderModule
    init(raw: WGPUShaderModule) { self.raw = raw }
    deinit { wgpuShaderModuleRelease(raw) }
}

public final class GPUBuffer {
    let raw: WGPUBuffer
    public let size: Int
    init(raw: WGPUBuffer, size: Int) { self.raw = raw; self.size = size }
    deinit { wgpuBufferRelease(raw) }
}

/// A sampled texture: RGBA8 (`.rgba8Unorm`) for images and glyph atlases, or the colour of a `RenderTarget`.
public final class GPUTexture {
    let raw: WGPUTexture
    let view: WGPUTextureView
    public let width: Int
    public let height: Int
    /// Rows are stored bottom-up, so sample with v flipped (WebGL2 render targets only;
    /// always false here).
    public let isFlipped = false
    init(raw: WGPUTexture, view: WGPUTextureView, width: Int, height: Int) {
        self.raw = raw; self.view = view; self.width = width; self.height = height
    }
    deinit {
        wgpuTextureViewRelease(view)
        wgpuTextureRelease(raw)
    }
}

/// An offscreen image to draw into, with `frame.offscreen(target)`, and then sample as
/// `color` (in `Canvas.drawImage`, for example). Its format is `GPUContext.surfaceFormat`, so
/// pipelines made for the window draw into it too. Passes with `clearDepth` get a depth
/// buffer of its own.
public final class RenderTarget {
    public let color: GPUTexture
    public var width: Int { color.width }
    public var height: Int { color.height }
    private let device: WGPUDevice
    private var depth: (texture: WGPUTexture, view: WGPUTextureView)?

    init(color: GPUTexture, device: WGPUDevice) {
        self.color = color; self.device = device
    }

    deinit {
        if let depth { wgpuTextureViewRelease(depth.view); wgpuTextureRelease(depth.texture) }
    }

    func depthView() -> WGPUTextureView {
        if let depth { return depth.view }
        let made = makeDepthTexture(device: device, width: width, height: height)
        depth = made
        return made.view
    }
}

func makeDepthTexture(device: WGPUDevice, width: Int, height: Int) -> (texture: WGPUTexture, view: WGPUTextureView) {
    var desc = WGPUTextureDescriptor()
    desc.usage = WGPUTextureUsage_RenderAttachment
    desc.dimension = WGPUTextureDimension_2D
    desc.size = WGPUExtent3D(width: UInt32(width), height: UInt32(height), depthOrArrayLayers: 1)
    desc.format = GPUContext.depthFormat.wgpu
    desc.mipLevelCount = 1
    desc.sampleCount = 1
    let texture = wgpuDeviceCreateTexture(device, &desc)!
    return (texture, wgpuTextureCreateView(texture, nil)!)
}

public final class Sampler {
    let raw: WGPUSampler
    init(raw: WGPUSampler) { self.raw = raw }
    deinit { wgpuSamplerRelease(raw) }
}

public final class RenderPipeline {
    let raw: WGPURenderPipeline
    init(raw: WGPURenderPipeline) { self.raw = raw }
    deinit { wgpuRenderPipelineRelease(raw) }
}

public final class BindGroup {
    let raw: WGPUBindGroup
    init(raw: WGPUBindGroup) { self.raw = raw }
    deinit { wgpuBindGroupRelease(raw) }
}

/// Where the window surface comes from; filled in by the platform layer.
public enum SurfaceSource {
    case wayland(display: UnsafeMutableRawPointer, surface: UnsafeMutableRawPointer)
    case xlib(display: UnsafeMutableRawPointer, window: UInt64)
}

// MARK: - Context

/// The GPU device plus the window surface it draws into.
public final class GPUContext {
    let instance: WGPUInstance
    let surface: WGPUSurface
    let adapter: WGPUAdapter
    let device: WGPUDevice
    let queue: WGPUQueue
    let rawFormat: WGPUTextureFormat
    let alphaMode: WGPUCompositeAlphaMode
    let surfaceUsage: WGPUTextureUsage
    /// Developer aid: when set, the next frame is also saved to this file (binary PPM).
    public var capturePath: String?

    /// Format of the textures the window shows. Use it as a pipeline's `colorFormat`.
    public let surfaceFormat: TextureFormat
    /// For logs: which graphics API is in use.
    public var backendName: String { "wgpu-native" }
    /// Drawable size in pixels.
    public private(set) var width: Int
    public private(set) var height: Int
    /// Counts `beginFrame` calls. Writes made during one frame all land before its drawing.
    public private(set) var frameIndex = 0

    /// Depth buffer for passes with `clearDepth`; created on first use, dropped on resize.
    private var depthTexture: WGPUTexture?
    private var depthTextureView: WGPUTextureView?

    public init(source: SurfaceSource, width: Int, height: Int) throws {
        guard let instance = wgpuCreateInstance(nil) else {
            throw GPUError.unavailable("wgpuCreateInstance failed")
        }
        guard let surface = makeSurface(instance: instance, source: source) else {
            wgpuInstanceRelease(instance)
            throw GPUError.unavailable("could not create a surface for the window")
        }
        let adapter = try requestAdapter(instance: instance, surface: surface)
        let device = try requestDevice(instance: instance, adapter: adapter)

        var caps = WGPUSurfaceCapabilities()
        _ = wgpuSurfaceGetCapabilities(surface, adapter, &caps)
        defer { wgpuSurfaceCapabilitiesFreeMembers(caps) }
        let formats = UnsafeBufferPointer(start: caps.formats, count: caps.formatCount)
        // Non-sRGB first, to match the browser's preferred canvas format.
        let preferred = [WGPUTextureFormat_BGRA8Unorm, WGPUTextureFormat_RGBA8Unorm]
        guard let format = preferred.first(where: formats.contains) ?? formats.first,
              let surfaceFormat = TextureFormat(wgpu: format) else {
            throw GPUError.unavailable("the surface offers no supported texture format")
        }

        self.instance = instance
        self.surface = surface
        self.adapter = adapter
        self.device = device
        self.queue = wgpuDeviceGetQueue(device)
        self.rawFormat = format
        self.surfaceFormat = surfaceFormat
        self.alphaMode = caps.alphaModeCount > 0 ? caps.alphaModes[0] : WGPUCompositeAlphaMode_Auto
        // Copying out of the window texture lets `capturePath` work, where the surface allows it.
        self.surfaceUsage = WGPUTextureUsage_RenderAttachment | (caps.usages & WGPUTextureUsage_CopySrc)
        self.width = max(width, 1)
        self.height = max(height, 1)
        configure()
    }

    deinit {
        releaseDepthTexture()
        wgpuQueueRelease(queue)
        wgpuDeviceRelease(device)
        wgpuAdapterRelease(adapter)
        wgpuSurfaceRelease(surface)
        wgpuInstanceRelease(instance)
    }

    private func configure() {
        var config = WGPUSurfaceConfiguration()
        config.device = device
        config.format = rawFormat
        config.usage = surfaceUsage
        config.width = UInt32(width)
        config.height = UInt32(height)
        config.alphaMode = alphaMode
        config.presentMode = WGPUPresentMode_Fifo
        wgpuSurfaceConfigure(surface, &config)
    }

    /// Call when the drawable size changes.
    public func resize(width: Int, height: Int) {
        guard width > 0, height > 0, width != self.width || height != self.height else { return }
        self.width = width
        self.height = height
        releaseDepthTexture()
        configure()
    }

    private func releaseDepthTexture() {
        if let view = depthTextureView { wgpuTextureViewRelease(view) }
        if let texture = depthTexture { wgpuTextureRelease(texture) }
        depthTextureView = nil
        depthTexture = nil
    }

    func depthView() -> WGPUTextureView {
        if let view = depthTextureView { return view }
        let (texture, view) = makeDepthTexture(device: device, width: width, height: height)
        depthTexture = texture
        depthTextureView = view
        return view
    }

    // MARK: Resource creation

    public func makeShaderModule(_ shader: ShaderSource, label: String = "") -> ShaderModule {
        var source = WGPUShaderSourceWGSL()
        source.chain.sType = WGPUSType_ShaderSourceWGSL
        let raw: WGPUShaderModule? = withStringView(shader.wgsl) { code in
            source.code = code
            return withChain(&source) { chain in
                withStringView(label) { label in
                    var desc = WGPUShaderModuleDescriptor()
                    desc.nextInChain = chain
                    desc.label = label
                    return wgpuDeviceCreateShaderModule(device, &desc)
                }
            }
        }
        return ShaderModule(raw: raw!)
    }

    public func makeBuffer(size: Int, usage: BufferUsage, label: String = "") -> GPUBuffer {
        let size = (size + 3) & ~3  // writes must be a multiple of 4 bytes
        let raw: WGPUBuffer? = withStringView(label) { label in
            var desc = WGPUBufferDescriptor()
            desc.label = label
            desc.usage = WGPUBufferUsage(usage.rawValue)
            desc.size = UInt64(size)
            return wgpuDeviceCreateBuffer(device, &desc)
        }
        return GPUBuffer(raw: raw!, size: size)
    }

    /// Copies `bytes` into `buffer` before the next submitted frame.
    public func write(bytes: UnsafeRawBufferPointer, to buffer: GPUBuffer, offset: Int = 0) {
        precondition(offset + bytes.count <= buffer.size, "write past the end of the buffer")
        wgpuQueueWriteBuffer(queue, buffer.raw, UInt64(offset), bytes.baseAddress, bytes.count)
    }

    /// An `.rgba8Unorm` texture to sample in shaders. Fill it with `write(pixels:to:region:)`.
    public func makeTexture(width: Int, height: Int, label: String = "") -> GPUTexture {
        let raw: WGPUTexture? = withStringView(label) { label in
            var desc = WGPUTextureDescriptor()
            desc.label = label
            desc.usage = WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopyDst
            desc.dimension = WGPUTextureDimension_2D
            desc.size = WGPUExtent3D(width: UInt32(width), height: UInt32(height), depthOrArrayLayers: 1)
            desc.format = WGPUTextureFormat_RGBA8Unorm
            desc.mipLevelCount = 1
            desc.sampleCount = 1
            return wgpuDeviceCreateTexture(device, &desc)
        }
        return GPUTexture(raw: raw!, view: wgpuTextureCreateView(raw!, nil)!, width: width, height: height)
    }

    /// An offscreen target of `width` x `height` pixels in the window's format.
    public func makeRenderTarget(width: Int, height: Int, label: String = "") -> RenderTarget {
        let width = max(1, width), height = max(1, height)
        let raw: WGPUTexture? = withStringView(label) { label in
            var desc = WGPUTextureDescriptor()
            desc.label = label
            desc.usage = WGPUTextureUsage_TextureBinding | WGPUTextureUsage_RenderAttachment
            desc.dimension = WGPUTextureDimension_2D
            desc.size = WGPUExtent3D(width: UInt32(width), height: UInt32(height), depthOrArrayLayers: 1)
            desc.format = surfaceFormat.wgpu
            desc.mipLevelCount = 1
            desc.sampleCount = 1
            return wgpuDeviceCreateTexture(device, &desc)
        }
        let color = GPUTexture(raw: raw!, view: wgpuTextureCreateView(raw!, nil)!, width: width, height: height)
        return RenderTarget(color: color, device: device)
    }

    func write(pixelBytes: UnsafeRawBufferPointer, to texture: GPUTexture, region: PixelRect) {
        var destination = WGPUTexelCopyTextureInfo()
        destination.texture = texture.raw
        destination.origin = WGPUOrigin3D(x: UInt32(region.x), y: UInt32(region.y), z: 0)
        destination.aspect = WGPUTextureAspect_All
        var layout = WGPUTexelCopyBufferLayout()
        layout.bytesPerRow = UInt32(region.width * 4)
        layout.rowsPerImage = UInt32(region.height)
        var size = WGPUExtent3D(width: UInt32(region.width), height: UInt32(region.height), depthOrArrayLayers: 1)
        wgpuQueueWriteTexture(queue, &destination, pixelBytes.baseAddress, region.width * region.height * 4, &layout, &size)
    }

    public func makeSampler(_ d: SamplerDescriptor = SamplerDescriptor()) -> Sampler {
        var desc = WGPUSamplerDescriptor()
        desc.addressModeU = d.addressModeU.wgpu
        desc.addressModeV = d.addressModeV.wgpu
        desc.addressModeW = WGPUAddressMode_ClampToEdge
        desc.magFilter = d.magFilter.wgpu
        desc.minFilter = d.minFilter.wgpu
        desc.mipmapFilter = WGPUMipmapFilterMode_Nearest
        desc.lodMinClamp = 0
        desc.lodMaxClamp = 32
        desc.maxAnisotropy = 1
        return Sampler(raw: wgpuDeviceCreateSampler(device, &desc)!)
    }

    public func makeRenderPipeline(_ d: RenderPipelineDescriptor) -> RenderPipeline {
        // Flatten every layout's attributes into one array so the pointers stay valid together.
        var attributes: [WGPUVertexAttribute] = []
        var ranges: [(start: Int, count: Int)] = []
        for layout in d.vertexBuffers {
            ranges.append((attributes.count, layout.attributes.count))
            for a in layout.attributes {
                var w = WGPUVertexAttribute()
                w.format = a.format.wgpu
                w.offset = UInt64(a.offset)
                w.shaderLocation = UInt32(a.location)
                attributes.append(w)
            }
        }

        let raw: WGPURenderPipeline? = attributes.withUnsafeBufferPointer { attributePtr in
            let layouts = d.vertexBuffers.enumerated().map { i, layout -> WGPUVertexBufferLayout in
                var w = WGPUVertexBufferLayout()
                w.stepMode = layout.stepMode.wgpu
                w.arrayStride = UInt64(layout.stride)
                w.attributeCount = ranges[i].count
                w.attributes = attributePtr.baseAddress.map { $0 + ranges[i].start }
                return w
            }
            var blend = d.blend.wgpu ?? WGPUBlendState()
            var target = WGPUColorTargetState()
            target.format = d.colorFormat.wgpu
            target.writeMask = WGPUColorWriteMask_All

            var depthState = WGPUDepthStencilState()
            if let depth = d.depth {
                let keep = WGPUStencilFaceState(
                    compare: WGPUCompareFunction_Always, failOp: WGPUStencilOperation_Keep,
                    depthFailOp: WGPUStencilOperation_Keep, passOp: WGPUStencilOperation_Keep)
                depthState.format = Self.depthFormat.wgpu
                // WGPUOptionalBool_False is 0, so this must always be set explicitly.
                depthState.depthWriteEnabled = depth.write ? WGPUOptionalBool_True : WGPUOptionalBool_False
                depthState.depthCompare = depth.compare.wgpu
                depthState.stencilFront = keep
                depthState.stencilBack = keep
            }

            return layouts.withUnsafeBufferPointer { layoutPtr in
              withUnsafePointer(to: &blend) { blendPtr in
                target.blend = d.blend == .replace ? nil : blendPtr
                return withUnsafePointer(to: target) { targetPtr in
                    withStringView(d.vertexEntry) { vertexEntry in
                        withStringView(d.fragmentEntry) { fragmentEntry in
                            withStringView(d.label) { label in
                                var fragment = WGPUFragmentState()
                                fragment.module = d.module.raw
                                fragment.entryPoint = fragmentEntry
                                fragment.targetCount = 1
                                fragment.targets = targetPtr
                                return withUnsafePointer(to: fragment) { fragmentPtr in
                                  withUnsafePointer(to: depthState) { depthPtr in
                                    var desc = WGPURenderPipelineDescriptor()
                                    desc.label = label
                                    desc.vertex.module = d.module.raw
                                    desc.vertex.entryPoint = vertexEntry
                                    desc.vertex.bufferCount = layoutPtr.count
                                    desc.vertex.buffers = layoutPtr.baseAddress
                                    desc.primitive.topology = d.topology.wgpu
                                    desc.primitive.frontFace = WGPUFrontFace_CCW
                                    desc.primitive.cullMode = d.cullMode.wgpu
                                    desc.multisample.count = 1
                                    desc.multisample.mask = .max
                                    desc.fragment = fragmentPtr
                                    desc.depthStencil = d.depth == nil ? nil : depthPtr
                                    return wgpuDeviceCreateRenderPipeline(device, &desc)
                                  }
                                }
                            }
                        }
                    }
                }
              }
            }
        }
        return RenderPipeline(raw: raw!)
    }

    /// Binds resources to `group` of a pipeline whose layout came from its shader.
    public func makeBindGroup(pipeline: RenderPipeline, group: Int, entries: [BindGroupEntry]) -> BindGroup {
        for e in entries { _ = GPULimits.uniformSlot(group: group, binding: e.binding) }
        let layout = wgpuRenderPipelineGetBindGroupLayout(pipeline.raw, UInt32(group))
        defer { wgpuBindGroupLayoutRelease(layout) }
        let wgpuEntries = entries.map { e -> WGPUBindGroupEntry in
            var w = WGPUBindGroupEntry()
            w.binding = UInt32(e.binding)
            switch e.resource {
            case .buffer(let buffer):
                w.buffer = buffer.raw
                w.offset = 0
                w.size = UInt64(buffer.size)
            case .texture(let texture):
                w.textureView = texture.view
            case .sampler(let sampler):
                w.sampler = sampler.raw
            }
            return w
        }
        let raw: WGPUBindGroup? = wgpuEntries.withUnsafeBufferPointer { ptr in
            var desc = WGPUBindGroupDescriptor()
            desc.layout = layout
            desc.entryCount = ptr.count
            desc.entries = ptr.baseAddress
            return wgpuDeviceCreateBindGroup(device, &desc)
        }
        return BindGroup(raw: raw!)
    }

    // MARK: Frames

    /// Gets the next window texture. Returns nil when no frame can be drawn right now
    /// (window minimised, surface out of date); just try again next frame.
    public func beginFrame() -> GPUFrame? {
        var surfaceTexture = WGPUSurfaceTexture()
        wgpuSurfaceGetCurrentTexture(surface, &surfaceTexture)
        switch surfaceTexture.status {
        case WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal,
             WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal:
            break
        case WGPUSurfaceGetCurrentTextureStatus_Timeout:
            if let t = surfaceTexture.texture { wgpuTextureRelease(t) }
            return nil
        default:
            if let t = surfaceTexture.texture { wgpuTextureRelease(t) }
            configure()
            return nil
        }
        let texture = surfaceTexture.texture!
        let view = wgpuTextureCreateView(texture, nil)!
        let encoder = wgpuDeviceCreateCommandEncoder(device, nil)!
        frameIndex += 1
        return GPUFrame(gpu: self, surface: texture, view: view, encoder: encoder, width: width, height: height)
    }

    /// Submits the frame's commands and shows it.
    public func endFrame(_ frame: GPUFrame) {
        if let path = capturePath {
            capturePath = nil
            capture(frame, to: path)
        }
        var commands: WGPUCommandBuffer? = wgpuCommandEncoderFinish(frame.encoder, nil)
        wgpuQueueSubmit(queue, 1, &commands)
        wgpuSurfacePresent(surface)
        wgpuCommandBufferRelease(commands)
        frame.release()
    }
}

// MARK: - Capture

extension GPUContext {
    /// Copies the frame's texture to a buffer, waits for it, and writes a PPM image.
    fileprivate func capture(_ frame: GPUFrame, to path: String) {
        guard surfaceUsage & WGPUTextureUsage_CopySrc != 0 else {
            print("[Jynx] capture: this surface can't be copied from"); return
        }
        let bytesPerRow = (width * 4 + 255) & ~255
        var desc = WGPUBufferDescriptor()
        desc.usage = WGPUBufferUsage_MapRead | WGPUBufferUsage_CopyDst
        desc.size = UInt64(bytesPerRow * height)
        let buffer = wgpuDeviceCreateBuffer(device, &desc)!
        defer { wgpuBufferRelease(buffer) }

        var source = WGPUTexelCopyTextureInfo()
        source.texture = frame.surface
        source.aspect = WGPUTextureAspect_All
        var destination = WGPUTexelCopyBufferInfo()
        destination.buffer = buffer
        destination.layout.bytesPerRow = UInt32(bytesPerRow)
        destination.layout.rowsPerImage = UInt32(height)
        var size = WGPUExtent3D(width: UInt32(width), height: UInt32(height), depthOrArrayLayers: 1)
        let encoder = wgpuDeviceCreateCommandEncoder(device, nil)!
        wgpuCommandEncoderCopyTextureToBuffer(frame.encoder, &source, &destination, &size)
        // Submit the frame's work so far plus the copy, then continue the frame in a new encoder.
        var commands: WGPUCommandBuffer? = wgpuCommandEncoderFinish(frame.encoder, nil)
        wgpuQueueSubmit(queue, 1, &commands)
        wgpuCommandBufferRelease(commands)
        wgpuCommandEncoderRelease(frame.encoder)
        frame.encoder = encoder

        let result = CallbackResult()
        var callback = WGPUBufferMapCallbackInfo()
        callback.mode = WGPUCallbackMode_AllowSpontaneous
        callback.userdata1 = Unmanaged.passUnretained(result).toOpaque()
        callback.callback = { status, message, userdata, _ in
            let result = Unmanaged<CallbackResult>.fromOpaque(userdata!).takeUnretainedValue()
            if status != WGPUMapAsyncStatus_Success { result.message = message.string }
            result.done = true
        }
        _ = wgpuBufferMapAsync(buffer, WGPUMapMode_Read, 0, Int(desc.size), callback)
        while !result.done { _ = wgpuDevicePoll(device, 1, nil) }
        guard result.message.isEmpty, let mapped = wgpuBufferGetConstMappedRange(buffer, 0, Int(desc.size)) else {
            print("[Jynx] capture failed: \(result.message)"); return
        }
        defer { wgpuBufferUnmap(buffer) }

        let bgra = surfaceFormat == .bgra8Unorm || surfaceFormat == .bgra8UnormSrgb
        var ppm = Array("P6\n\(width) \(height)\n255\n".utf8)
        ppm.reserveCapacity(ppm.count + width * height * 3)
        let bytes = mapped.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let p = bytes + y * bytesPerRow + x * 4
                ppm += bgra ? [p[2], p[1], p[0]] : [p[0], p[1], p[2]]
            }
        }
        guard let file = fopen(path, "wb") else { print("[Jynx] capture: can't write \(path)"); return }
        _ = ppm.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, file) }
        fclose(file)
        print("[Jynx] captured \(width)x\(height) frame to \(path)")
    }
}

// MARK: - Frame and render pass

/// One frame's drawing into the window, or into a `RenderTarget` (`offscreen(_:)`).
public final class GPUFrame {
    public let gpu: GPUContext
    /// Size of the frame's target in pixels: the window, or the render target.
    public let width: Int
    public let height: Int
    /// The window texture (nil for an offscreen frame).
    let surface: WGPUTexture?
    let view: WGPUTextureView
    private let target: RenderTarget?
    private let parent: GPUFrame?
    private var ownEncoder: WGPUCommandEncoder?
    /// Whether a render pass has drawn into the target yet this frame.
    public private(set) var hasContent = false
    /// Limits the drawing of every render pass begun from now on to this rect: scissor rects
    /// set inside a pass are cut to it too. Clears (`renderPass(clear:)`) still fill the whole
    /// target. Layers that set `Layer.clipsToRect` are drawn with this set to their rect.
    /// Offscreen frames don't inherit it.
    public var clipRect: PixelRect?

    /// The command encoder; offscreen frames record into their parent's.
    var encoder: WGPUCommandEncoder {
        get { parent?.encoder ?? ownEncoder! }
        set { if let parent { parent.encoder = newValue } else { ownEncoder = newValue } }
    }

    init(gpu: GPUContext, surface: WGPUTexture, view: WGPUTextureView, encoder: WGPUCommandEncoder, width: Int, height: Int) {
        self.gpu = gpu; self.surface = surface; self.view = view; self.ownEncoder = encoder
        self.width = width; self.height = height
        target = nil; parent = nil
    }

    private init(parent: GPUFrame, target: RenderTarget) {
        gpu = parent.gpu; surface = nil; view = target.color.view
        width = target.width; height = target.height
        self.target = target; self.parent = parent
    }

    func release() {
        guard let surface, let ownEncoder else { return }
        wgpuCommandEncoderRelease(ownEncoder)
        wgpuTextureViewRelease(view)
        wgpuTextureRelease(surface)
    }

    /// A frame drawing into `target`, recorded as part of this one (before whatever this
    /// frame draws next). Don't call it inside a render pass.
    public func offscreen(_ target: RenderTarget) -> GPUFrame {
        GPUFrame(parent: self, target: target)
    }

    /// Records a render pass, then runs `body`. `clear` fills the target with a colour first;
    /// nil keeps what earlier passes drew this frame (transparent black if none has).
    /// Pass `clearDepth` (usually 1) to give the pass a depth buffer, for pipelines with `depth`.
    public func renderPass(clear: Color? = nil, clearDepth: Double? = nil, _ body: (RenderPass) -> Void) {
        let clearColor = clear ?? (hasContent ? nil : Color(r: 0, g: 0, b: 0, a: 0))
        hasContent = true
        var attachment = WGPURenderPassColorAttachment()
        attachment.view = view
        attachment.depthSlice = .max  // WGPU_DEPTH_SLICE_UNDEFINED
        attachment.loadOp = clearColor == nil ? WGPULoadOp_Load : WGPULoadOp_Clear
        attachment.storeOp = WGPUStoreOp_Store
        if let c = clearColor { attachment.clearValue = WGPUColor(r: c.r, g: c.g, b: c.b, a: c.a) }
        var depth = WGPURenderPassDepthStencilAttachment()
        if let clearDepth {
            depth.view = target?.depthView() ?? gpu.depthView()
            depth.depthLoadOp = WGPULoadOp_Clear
            depth.depthStoreOp = WGPUStoreOp_Discard
            depth.depthClearValue = Float(clearDepth)
        }
        let raw: WGPURenderPassEncoder = withUnsafePointer(to: attachment) { ptr in
            withUnsafePointer(to: depth) { depthPtr in
                var desc = WGPURenderPassDescriptor()
                desc.colorAttachmentCount = 1
                desc.colorAttachments = ptr
                desc.depthStencilAttachment = clearDepth == nil ? nil : depthPtr
                return wgpuCommandEncoderBeginRenderPass(encoder, &desc)
            }
        }
        let pass = RenderPass(raw: raw, width: width, height: height, hasDepth: clearDepth != nil, clipRect: clipRect)
        if let clipRect { pass.setScissorRect(clipRect) }
        body(pass)
        wgpuRenderPassEncoderEnd(raw)
        wgpuRenderPassEncoderRelease(raw)
    }
}

public struct RenderPass {
    let raw: WGPURenderPassEncoder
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
        wgpuRenderPassEncoderSetScissorRect(raw, UInt32(r.x), UInt32(r.y), UInt32(r.width), UInt32(r.height))
    }

    public func setPipeline(_ pipeline: RenderPipeline) {
        wgpuRenderPassEncoderSetPipeline(raw, pipeline.raw)
    }

    public func setBindGroup(_ index: Int, _ group: BindGroup) {
        wgpuRenderPassEncoderSetBindGroup(raw, UInt32(index), group.raw, 0, nil)
    }

    /// Vertices are read from `offset` bytes into `buffer`.
    public func setVertexBuffer(_ slot: Int, _ buffer: GPUBuffer, offset: Int = 0) {
        wgpuRenderPassEncoderSetVertexBuffer(raw, UInt32(slot), buffer.raw, UInt64(offset), UInt64(buffer.size - offset))
    }

    public func setIndexBuffer(_ buffer: GPUBuffer, format: IndexFormat) {
        wgpuRenderPassEncoderSetIndexBuffer(raw, buffer.raw, format.wgpu, 0, UInt64(buffer.size))
    }

    public func draw(vertexCount: Int, instanceCount: Int = 1, firstVertex: Int = 0, firstInstance: Int = 0) {
        precondition(firstInstance == 0, "firstInstance must be 0 (WebGL2 can't do otherwise)")
        wgpuRenderPassEncoderDraw(raw, UInt32(vertexCount), UInt32(instanceCount), UInt32(firstVertex), UInt32(firstInstance))
    }

    public func drawIndexed(indexCount: Int, instanceCount: Int = 1, firstIndex: Int = 0) {
        wgpuRenderPassEncoderDrawIndexed(raw, UInt32(indexCount), UInt32(instanceCount), UInt32(firstIndex), 0, 0)
    }
}

// MARK: - Setup helpers

/// Receives the result of a wgpu callback through its userdata pointer.
private final class CallbackResult {
    var handle: OpaquePointer?
    var message = ""
    var done = false
}

private func makeSurface(instance: WGPUInstance, source: SurfaceSource) -> WGPUSurface? {
    var desc = WGPUSurfaceDescriptor()
    switch source {
    case let .wayland(display, surface):
        var src = WGPUSurfaceSourceWaylandSurface()
        src.chain.sType = WGPUSType_SurfaceSourceWaylandSurface
        src.display = display
        src.surface = surface
        return withChain(&src) { chain in
            desc.nextInChain = chain
            return wgpuInstanceCreateSurface(instance, &desc)
        }
    case let .xlib(display, window):
        var src = WGPUSurfaceSourceXlibWindow()
        src.chain.sType = WGPUSType_SurfaceSourceXlibWindow
        src.display = display
        src.window = window
        return withChain(&src) { chain in
            desc.nextInChain = chain
            return wgpuInstanceCreateSurface(instance, &desc)
        }
    }
}

private func requestAdapter(instance: WGPUInstance, surface: WGPUSurface) throws -> WGPUAdapter {
    let result = CallbackResult()
    var options = WGPURequestAdapterOptions()
    options.compatibleSurface = surface
    options.powerPreference = WGPUPowerPreference_HighPerformance
    var callback = WGPURequestAdapterCallbackInfo()
    callback.mode = WGPUCallbackMode_AllowSpontaneous
    callback.userdata1 = Unmanaged.passUnretained(result).toOpaque()
    callback.callback = { status, adapter, message, userdata, _ in
        let result = Unmanaged<CallbackResult>.fromOpaque(userdata!).takeUnretainedValue()
        if status == WGPURequestAdapterStatus_Success { result.handle = adapter } else { result.message = message.string }
        result.done = true
    }
    _ = wgpuInstanceRequestAdapter(instance, &options, callback)
    wait(for: result, instance: instance)
    guard let adapter = result.handle else { throw GPUError.unavailable("no adapter: \(result.message)") }
    return adapter
}

private func requestDevice(instance: WGPUInstance, adapter: WGPUAdapter) throws -> WGPUDevice {
    let result = CallbackResult()
    var desc = WGPUDeviceDescriptor()
    desc.uncapturedErrorCallbackInfo.callback = { _, type, message, _, _ in
        print("[Jynx GPU error \(type.rawValue)] \(message.string)")
    }
    desc.deviceLostCallbackInfo.mode = WGPUCallbackMode_AllowSpontaneous
    desc.deviceLostCallbackInfo.callback = { _, reason, message, _, _ in
        if reason != WGPUDeviceLostReason_Destroyed && reason != WGPUDeviceLostReason_CallbackCancelled {
            print("[Jynx GPU] device lost (\(reason.rawValue)): \(message.string)")
        }
    }
    var callback = WGPURequestDeviceCallbackInfo()
    callback.mode = WGPUCallbackMode_AllowSpontaneous
    callback.userdata1 = Unmanaged.passUnretained(result).toOpaque()
    callback.callback = { status, device, message, userdata, _ in
        let result = Unmanaged<CallbackResult>.fromOpaque(userdata!).takeUnretainedValue()
        if status == WGPURequestDeviceStatus_Success { result.handle = device } else { result.message = message.string }
        result.done = true
    }
    _ = wgpuAdapterRequestDevice(adapter, &desc, callback)
    wait(for: result, instance: instance)
    guard let device = result.handle else { throw GPUError.unavailable("no device: \(result.message)") }
    return device
}

/// wgpu-native usually answers inside the request call; otherwise pump events a while.
private func wait(for result: CallbackResult, instance: WGPUInstance) {
    var tries = 0
    while !result.done && tries < 10_000 {
        wgpuInstanceProcessEvents(instance)
        tries += 1
    }
}

/// Points a descriptor's `nextInChain` at an extension struct whose first field is a WGPUChainedStruct.
private func withChain<S, R>(_ value: inout S, _ body: (UnsafeMutablePointer<WGPUChainedStruct>) -> R) -> R {
    withUnsafeMutablePointer(to: &value) { ptr in
        UnsafeMutableRawPointer(ptr).withMemoryRebound(to: WGPUChainedStruct.self, capacity: 1, body)
    }
}

/// Passes a Swift string to wgpu as a (pointer, length) view, valid only inside `body`.
private func withStringView<R>(_ string: String, _ body: (WGPUStringView) -> R) -> R {
    var string = string
    return string.withUTF8 { utf8 in
        let data = utf8.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) }
        return body(WGPUStringView(data: data, length: utf8.count))
    }
}

extension WGPUStringView {
    var string: String {
        guard let data else { return "" }
        if length == -1 { return String(cString: data) }  // WGPU_STRLEN: null-terminated
        return String(decoding: UnsafeRawBufferPointer(start: data, count: length), as: UTF8.self)
    }
}

// MARK: - Enum mapping

extension TextureFormat {
    var wgpu: WGPUTextureFormat {
        switch self {
        case .bgra8Unorm: return WGPUTextureFormat_BGRA8Unorm
        case .rgba8Unorm: return WGPUTextureFormat_RGBA8Unorm
        case .bgra8UnormSrgb: return WGPUTextureFormat_BGRA8UnormSrgb
        case .rgba8UnormSrgb: return WGPUTextureFormat_RGBA8UnormSrgb
        case .depth24Plus: return WGPUTextureFormat_Depth24Plus
        case .depth32Float: return WGPUTextureFormat_Depth32Float
        }
    }

    init?(wgpu: WGPUTextureFormat) {
        switch wgpu {
        case WGPUTextureFormat_BGRA8Unorm: self = .bgra8Unorm
        case WGPUTextureFormat_RGBA8Unorm: self = .rgba8Unorm
        case WGPUTextureFormat_BGRA8UnormSrgb: self = .bgra8UnormSrgb
        case WGPUTextureFormat_RGBA8UnormSrgb: self = .rgba8UnormSrgb
        default: return nil
        }
    }
}

extension BlendMode {
    var wgpu: WGPUBlendState? {
        func component(_ src: WGPUBlendFactor, _ dst: WGPUBlendFactor) -> WGPUBlendComponent {
            WGPUBlendComponent(operation: WGPUBlendOperation_Add, srcFactor: src, dstFactor: dst)
        }
        switch self {
        case .replace:
            return nil
        case .alpha:
            return WGPUBlendState(color: component(WGPUBlendFactor_SrcAlpha, WGPUBlendFactor_OneMinusSrcAlpha),
                                  alpha: component(WGPUBlendFactor_One, WGPUBlendFactor_OneMinusSrcAlpha))
        case .premultipliedAlpha:
            let c = component(WGPUBlendFactor_One, WGPUBlendFactor_OneMinusSrcAlpha)
            return WGPUBlendState(color: c, alpha: c)
        case .additive:
            let c = component(WGPUBlendFactor_One, WGPUBlendFactor_One)
            return WGPUBlendState(color: c, alpha: c)
        }
    }
}

extension FilterMode {
    var wgpu: WGPUFilterMode { self == .nearest ? WGPUFilterMode_Nearest : WGPUFilterMode_Linear }
}

extension AddressMode {
    var wgpu: WGPUAddressMode {
        switch self {
        case .clampToEdge: return WGPUAddressMode_ClampToEdge
        case .repeat: return WGPUAddressMode_Repeat
        case .mirrorRepeat: return WGPUAddressMode_MirrorRepeat
        }
    }
}

extension IndexFormat {
    var wgpu: WGPUIndexFormat { self == .uint16 ? WGPUIndexFormat_Uint16 : WGPUIndexFormat_Uint32 }
}

extension CullMode {
    var wgpu: WGPUCullMode {
        switch self {
        case .none: return WGPUCullMode_None
        case .back: return WGPUCullMode_Back
        case .front: return WGPUCullMode_Front
        }
    }
}

extension CompareFunction {
    var wgpu: WGPUCompareFunction {
        switch self {
        case .never: return WGPUCompareFunction_Never
        case .less: return WGPUCompareFunction_Less
        case .equal: return WGPUCompareFunction_Equal
        case .lessEqual: return WGPUCompareFunction_LessEqual
        case .greater: return WGPUCompareFunction_Greater
        case .notEqual: return WGPUCompareFunction_NotEqual
        case .greaterEqual: return WGPUCompareFunction_GreaterEqual
        case .always: return WGPUCompareFunction_Always
        }
    }
}

extension VertexFormat {
    var wgpu: WGPUVertexFormat {
        switch self {
        case .float32: return WGPUVertexFormat_Float32
        case .float32x2: return WGPUVertexFormat_Float32x2
        case .float32x3: return WGPUVertexFormat_Float32x3
        case .float32x4: return WGPUVertexFormat_Float32x4
        case .uint32: return WGPUVertexFormat_Uint32
        case .sint32: return WGPUVertexFormat_Sint32
        case .unorm8x4: return WGPUVertexFormat_Unorm8x4
        }
    }
}

extension VertexStepMode {
    var wgpu: WGPUVertexStepMode {
        switch self {
        case .vertex: return WGPUVertexStepMode_Vertex
        case .instance: return WGPUVertexStepMode_Instance
        }
    }
}

extension PrimitiveTopology {
    var wgpu: WGPUPrimitiveTopology {
        switch self {
        case .pointList: return WGPUPrimitiveTopology_PointList
        case .lineList: return WGPUPrimitiveTopology_LineList
        case .lineStrip: return WGPUPrimitiveTopology_LineStrip
        case .triangleList: return WGPUPrimitiveTopology_TriangleList
        case .triangleStrip: return WGPUPrimitiveTopology_TriangleStrip
        }
    }
}
#endif
