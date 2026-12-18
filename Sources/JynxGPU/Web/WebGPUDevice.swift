// WebGPU implementation of the browser backend (navigator.gpu).
#if os(WASI)
import JavaScriptKit
import JynxCore

final class WebGPUDevice {
    let device: JSObject
    let queue: JSObject
    let context: JSObject
    let format: TextureFormat
    private var errorHandler: JSClosure?
    /// Depth buffer for passes with `clearDepth`, recreated when the canvas size changes.
    private var depthTexture: (texture: JSObject, view: JSObject, width: Int, height: Int)?

    private init(device: JSObject, context: JSObject, format: TextureFormat) {
        self.device = device
        self.queue = device["queue"].object!
        self.context = context
        self.format = format
    }

    /// Throws before touching the canvas if WebGPU is unusable, so WebGL2 can still take it.
    nonisolated(nonsending) static func create(canvas: JSObject) async throws -> WebGPUDevice {
        guard let gpu = JSObject.global.navigator.gpu.object else {
            throw GPUError.unavailable("this browser has WebGPU turned off (navigator.gpu is missing)")
        }
        guard let adapter = try await awaitPromise(gpu.requestAdapter!()).object else {
            throw GPUError.unavailable("no WebGPU adapter")
        }
        guard let device = try await awaitPromise(adapter.requestDevice!()).object else {
            throw GPUError.unavailable("could not create a WebGPU device")
        }
        let formatName = gpu.getPreferredCanvasFormat!().string ?? "bgra8unorm"
        guard let format = TextureFormat(js: formatName) else {
            throw GPUError.unavailable("unsupported canvas format \(formatName)")
        }
        guard let context = canvas.getContext!("webgpu").object else {
            throw GPUError.unavailable("could not get a WebGPU canvas context")
        }
        _ = context.configure!(jsObject([
            "device": device,
            "format": formatName,
            "alphaMode": "opaque",
        ]))

        let result = WebGPUDevice(device: device, context: context, format: format)
        let handler = JSClosure { args in
            print("[Jynx GPU error] \(args.first?.error.message.string ?? "unknown")")
            return .undefined
        }
        result.errorHandler = handler
        device["onuncapturederror"] = .object(handler)
        return result
    }

    func makeShaderModule(wgsl: String, label: String) -> JSObject {
        device.createShaderModule!(jsObject(["label": label, "code": wgsl])).object!
    }

    func makeBuffer(size: Int, usage: BufferUsage, label: String) -> JSObject {
        device.createBuffer!(jsObject(["label": label, "size": size, "usage": Int(usage.rawValue)])).object!
    }

    func write(_ bytes: JSTypedArray<UInt8>, to buffer: JSObject, offset: Int) {
        _ = queue.writeBuffer!(buffer, offset, bytes)
    }

    func makeTexture(width: Int, height: Int, label: String) -> JSObject {
        device.createTexture!(jsObject([
            "label": label,
            "size": jsArray([width, height]),
            "format": "rgba8unorm",
            "usage": 0x04 | 0x02,  // TEXTURE_BINDING | COPY_DST
        ])).object!
    }

    func write(_ bytes: JSTypedArray<UInt8>, to texture: JSObject, region: PixelRect) {
        _ = queue.writeTexture!(
            jsObject(["texture": texture, "origin": jsObject(["x": region.x, "y": region.y])]),
            bytes,
            jsObject(["bytesPerRow": region.width * 4, "rowsPerImage": region.height]),
            jsArray([region.width, region.height]))
    }

    func makeSampler(_ d: SamplerDescriptor) -> JSObject {
        device.createSampler!(jsObject([
            "magFilter": d.magFilter.js,
            "minFilter": d.minFilter.js,
            "addressModeU": d.addressModeU.js,
            "addressModeV": d.addressModeV.js,
        ])).object!
    }

    func depthView(width: Int, height: Int) -> JSObject {
        if let depth = depthTexture, depth.width == width, depth.height == height { return depth.view }
        if let old = depthTexture { _ = old.texture.destroy!() }
        let (texture, view) = makeDepthTexture(width: width, height: height)
        depthTexture = (texture, view, width, height)
        return view
    }

    func makeDepthTexture(width: Int, height: Int) -> (texture: JSObject, view: JSObject) {
        let texture = device.createTexture!(jsObject([
            "size": jsArray([width, height]),
            "format": GPUContext.depthFormat.js,
            "usage": 0x10,  // GPUTextureUsage.RENDER_ATTACHMENT
        ])).object!
        return (texture, texture.createView!().object!)
    }

    /// A texture in the canvas format to render into and then sample.
    func makeRenderTexture(width: Int, height: Int, label: String) -> JSObject {
        device.createTexture!(jsObject([
            "label": label,
            "size": jsArray([width, height]),
            "format": format.js,
            "usage": 0x04 | 0x10,  // TEXTURE_BINDING | RENDER_ATTACHMENT
        ])).object!
    }

    func makeRenderPipeline(_ d: RenderPipelineDescriptor) -> JSObject {
        let buffers = d.vertexBuffers.map { layout in
            jsObject([
                "arrayStride": layout.stride,
                "stepMode": layout.stepMode.js,
                "attributes": jsArray(layout.attributes.map { a in
                    jsObject(["format": a.format.js, "offset": a.offset, "shaderLocation": a.location])
                }),
            ])
        }
        let depthStencil: JSValue = d.depth.map { depth in
            .object(jsObject([
                "format": GPUContext.depthFormat.js,
                "depthWriteEnabled": depth.write,
                "depthCompare": depth.compare.js,
            ]))
        } ?? .undefined
        return device.createRenderPipeline!(jsObject([
            "label": d.label,
            "depthStencil": depthStencil,
            "layout": "auto",
            "vertex": jsObject([
                "module": d.module.webgpu!,
                "entryPoint": d.vertexEntry,
                "buffers": jsArray(buffers),
            ]),
            "fragment": jsObject([
                "module": d.module.webgpu!,
                "entryPoint": d.fragmentEntry,
                "targets": jsArray([jsObject(["format": d.colorFormat.js, "blend": d.blend.js])]),
            ]),
            "primitive": jsObject(["topology": d.topology.js, "frontFace": "ccw", "cullMode": d.cullMode.js]),
        ])).object!
    }

    func makeBindGroup(pipeline: JSObject, group: Int, entries: [BindGroupEntry]) -> JSObject {
        device.createBindGroup!(jsObject([
            "layout": pipeline.getBindGroupLayout!(group),
            "entries": jsArray(entries.map { e -> JSObject in
                let resource: JSValue
                switch e.resource {
                case .buffer(let buffer): resource = .object(jsObject(["buffer": buffer.raw]))
                case .texture(let texture): resource = .object(texture.view!)
                case .sampler(let sampler): resource = .object(sampler.raw)
                }
                return jsObject(["binding": e.binding, "resource": resource])
            }),
        ])).object!
    }

    func beginFrame() -> (view: JSObject, encoder: JSObject)? {
        guard let texture = context.getCurrentTexture!().object,
              let view = texture.createView!().object,
              let encoder = device.createCommandEncoder!().object else { return nil }
        return (view, encoder)
    }

    /// `clear` nil loads the target's contents instead.
    static func beginRenderPass(encoder: JSObject, view: JSObject, clear: Color?, depthView: JSObject?, clearDepth: Double) -> JSObject {
        let depthAttachment: JSValue = depthView.map { depthView in
            .object(jsObject([
                "view": depthView,
                "depthClearValue": clearDepth,
                "depthLoadOp": "clear",
                "depthStoreOp": "discard",
            ]))
        } ?? .undefined
        let c = clear ?? Color(r: 0, g: 0, b: 0, a: 0)
        return encoder.beginRenderPass!(jsObject([
            "colorAttachments": jsArray([jsObject([
                "view": view,
                "clearValue": jsObject(["r": c.r, "g": c.g, "b": c.b, "a": c.a]),
                "loadOp": clear == nil ? "load" : "clear",
                "storeOp": "store",
            ])]),
            "depthStencilAttachment": depthAttachment,
        ])).object!
    }

    func submit(_ encoder: JSObject) {
        _ = queue.submit!(jsArray([encoder.finish!()]))
    }
}

// MARK: - Enum mapping

extension TextureFormat {
    var js: String {
        switch self {
        case .bgra8Unorm: return "bgra8unorm"
        case .rgba8Unorm: return "rgba8unorm"
        case .bgra8UnormSrgb: return "bgra8unorm-srgb"
        case .rgba8UnormSrgb: return "rgba8unorm-srgb"
        case .depth24Plus: return "depth24plus"
        case .depth32Float: return "depth32float"
        }
    }

    init?(js: String) {
        switch js {
        case "bgra8unorm": self = .bgra8Unorm
        case "rgba8unorm": self = .rgba8Unorm
        case "bgra8unorm-srgb": self = .bgra8UnormSrgb
        case "rgba8unorm-srgb": self = .rgba8UnormSrgb
        default: return nil
        }
    }
}

extension BlendMode {
    var js: JSValue {
        func blend(_ color: (String, String), _ alpha: (String, String)) -> JSValue {
            .object(jsObject([
                "color": jsObject(["operation": "add", "srcFactor": color.0, "dstFactor": color.1]),
                "alpha": jsObject(["operation": "add", "srcFactor": alpha.0, "dstFactor": alpha.1]),
            ]))
        }
        switch self {
        case .replace: return .undefined
        case .alpha: return blend(("src-alpha", "one-minus-src-alpha"), ("one", "one-minus-src-alpha"))
        case .premultipliedAlpha: return blend(("one", "one-minus-src-alpha"), ("one", "one-minus-src-alpha"))
        case .additive: return blend(("one", "one"), ("one", "one"))
        }
    }
}

extension FilterMode {
    var js: String { self == .nearest ? "nearest" : "linear" }
}

extension AddressMode {
    var js: String {
        switch self {
        case .clampToEdge: return "clamp-to-edge"
        case .repeat: return "repeat"
        case .mirrorRepeat: return "mirror-repeat"
        }
    }
}

extension IndexFormat {
    var js: String { self == .uint16 ? "uint16" : "uint32" }
}

extension CullMode {
    var js: String {
        switch self {
        case .none: return "none"
        case .back: return "back"
        case .front: return "front"
        }
    }
}

extension CompareFunction {
    var js: String {
        switch self {
        case .never: return "never"
        case .less: return "less"
        case .equal: return "equal"
        case .lessEqual: return "less-equal"
        case .greater: return "greater"
        case .notEqual: return "not-equal"
        case .greaterEqual: return "greater-equal"
        case .always: return "always"
        }
    }
}

extension VertexFormat {
    var js: String {
        switch self {
        case .float32: return "float32"
        case .float32x2: return "float32x2"
        case .float32x3: return "float32x3"
        case .float32x4: return "float32x4"
        case .uint32: return "uint32"
        case .sint32: return "sint32"
        case .unorm8x4: return "unorm8x4"
        }
    }
}

extension VertexStepMode {
    var js: String {
        switch self {
        case .vertex: return "vertex"
        case .instance: return "instance"
        }
    }
}

extension PrimitiveTopology {
    var js: String {
        switch self {
        case .pointList: return "point-list"
        case .lineList: return "line-list"
        case .lineStrip: return "line-strip"
        case .triangleList: return "triangle-list"
        case .triangleStrip: return "triangle-strip"
        }
    }
}
#endif
