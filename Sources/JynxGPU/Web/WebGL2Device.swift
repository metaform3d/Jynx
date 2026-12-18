// WebGL2 implementation of the browser backend: the fallback when WebGPU is turned off,
// which is the default in Linux browsers. Shaders are the GLSL ES 3.00 that the
// JynxShaders plugin generated from WGSL with naga.
#if os(WASI)
import JavaScriptKit
import JynxCore

/// WebGL2 constants (values from the WebGL 2.0 spec), to avoid looking them up in JS.
enum GL {
    static let arrayBuffer = 0x8892
    static let elementArrayBuffer = 0x8893
    static let uniformBuffer = 0x8A11
    static let dynamicDraw = 0x88E8
    static let float = 0x1406
    static let int = 0x1404
    static let unsignedInt = 0x1405
    static let unsignedByte = 0x1401
    static let colorBufferBit = 0x4000
    static let depthBufferBit = 0x0100
    static let depthTest = 0x0B71
    static let cullFace = 0x0B44
    static let front = 0x0404
    static let back = 0x0405
    static let ccw = 0x0901
    static let unsignedShort = 0x1403
    static let vertexShader = 0x8B31
    static let fragmentShader = 0x8B30
    static let compileStatus = 0x8B81
    static let linkStatus = 0x8B82
    static let activeUniformBlocks = 0x8A36
    static let framebuffer = 0x8D40
    static let blend = 0x0BE2
    static let scissorTest = 0x0C11
    static let zero = 0
    static let one = 1
    static let srcAlpha = 0x0302
    static let oneMinusSrcAlpha = 0x0303
    static let texture2D = 0x0DE1
    static let texture0 = 0x84C0
    static let rgba = 0x1908
    static let rgba8 = 0x8058
    static let textureMagFilter = 0x2800
    static let textureMinFilter = 0x2801
    static let textureWrapS = 0x2802
    static let textureWrapT = 0x2803
    static let nearest = 0x2600
    static let linear = 0x2601
    static let clampToEdge = 0x812F
    static let repeatWrap = 0x2901
    static let mirroredRepeat = 0x8370
    static let activeUniforms = 0x8B86
    static let sampler2D = 0x8B5E
    static let currentProgram = 0x8B8D
    static let colorAttachment0 = 0x8CE0
    static let depthAttachment = 0x8D00
    static let renderbuffer = 0x8D41
    static let depthComponent24 = 0x81A6
}

final class WebGL2Device {
    let gl: JSObject
    /// Vertex attribute locations currently enabled, so unused ones can be switched off.
    private var enabledAttributes: Set<Int> = []
    /// Set when texture uploads disturbed the texture bound to the active unit.
    var textureBindingsChanged = false

    init(canvas: JSObject, preserveDrawingBuffer: Bool = false) throws {
        // No antialiasing, matching the WebGPU canvas. The default framebuffer's depth buffer
        // serves passes with `clearDepth`. Preserving the drawing buffer (slower) lets tests
        // read the canvas at any time.
        let options = jsObject(["alpha": false, "antialias": false, "depth": true, "premultipliedAlpha": false,
                                "preserveDrawingBuffer": preserveDrawingBuffer])
        guard let gl = canvas.getContext!("webgl2", options).object else {
            throw GPUError.unavailable("this browser has no WebGL2")
        }
        self.gl = gl
    }

    // MARK: Buffers

    /// Index buffers must stay index buffers in WebGL2; everything else can be rebound freely.
    static func target(for usage: BufferUsage) -> Int {
        if usage.contains(.index) { return GL.elementArrayBuffer }
        if usage.contains(.uniform) { return GL.uniformBuffer }
        return GL.arrayBuffer
    }

    func makeBuffer(size: Int, usage: BufferUsage) -> JSObject {
        let buffer = gl.createBuffer!().object!
        let target = Self.target(for: usage)
        _ = gl.bindBuffer!(target, buffer)
        _ = gl.bufferData!(target, size, GL.dynamicDraw)
        return buffer
    }

    func write(_ bytes: JSTypedArray<UInt8>, to buffer: GPUBuffer, offset: Int) {
        let target = Self.target(for: buffer.usage)
        _ = gl.bindBuffer!(target, buffer.raw)
        _ = gl.bufferSubData!(target, offset, bytes)
    }

    // MARK: Textures

    func makeTexture(width: Int, height: Int) -> JSObject {
        let texture = gl.createTexture!().object!
        _ = gl.bindTexture!(GL.texture2D, texture)
        _ = gl.texStorage2D!(GL.texture2D, 1, GL.rgba8, width, height)
        // Usable even without a sampler bound; samplers override these.
        _ = gl.texParameteri!(GL.texture2D, GL.textureMinFilter, GL.linear)
        _ = gl.texParameteri!(GL.texture2D, GL.textureWrapS, GL.clampToEdge)
        _ = gl.texParameteri!(GL.texture2D, GL.textureWrapT, GL.clampToEdge)
        textureBindingsChanged = true
        return texture
    }

    func write(_ bytes: JSTypedArray<UInt8>, to texture: JSObject, region: PixelRect) {
        _ = gl.bindTexture!(GL.texture2D, texture)
        _ = gl.texSubImage2D!(GL.texture2D, 0, region.x, region.y, region.width, region.height, GL.rgba, GL.unsignedByte, bytes)
        textureBindingsChanged = true
    }

    func makeSampler(_ d: SamplerDescriptor) -> JSObject {
        let sampler = gl.createSampler!().object!
        _ = gl.samplerParameteri!(sampler, GL.textureMagFilter, d.magFilter.gl)
        _ = gl.samplerParameteri!(sampler, GL.textureMinFilter, d.minFilter.gl)
        _ = gl.samplerParameteri!(sampler, GL.textureWrapS, d.addressModeU.gl)
        _ = gl.samplerParameteri!(sampler, GL.textureWrapT, d.addressModeV.gl)
        return sampler
    }

    // MARK: Programs

    /// The linked program, and the texture unit given to each texture binding (by uniform slot).
    func makeProgram(_ d: RenderPipelineDescriptor) -> (JSObject, [Int: Int]) {
        let vertex = compile(GL.vertexShader, d.module, entry: d.vertexEntry)
        let fragment = compile(GL.fragmentShader, d.module, entry: d.fragmentEntry)
        let program = gl.createProgram!().object!
        _ = gl.attachShader!(program, vertex)
        _ = gl.attachShader!(program, fragment)
        _ = gl.linkProgram!(program)
        if gl.getProgramParameter!(program, GL.linkStatus).boolean != true {
            print("[Jynx GL] linking '\(d.label)' failed: \(gl.getProgramInfoLog!(program).string ?? "")")
        }
        _ = gl.deleteShader!(vertex)
        _ = gl.deleteShader!(fragment)

        // Uniform blocks are named jynx_g<group>_b<binding> by JynxShaderTool;
        // point each at its slot in WebGL2's single list of uniform-buffer bindings.
        let blockCount = Int(gl.getProgramParameter!(program, GL.activeUniformBlocks).number ?? 0)
        for index in 0..<blockCount {
            guard let name = gl.getActiveUniformBlockName!(program, index).string,
                  let slot = Self.uniformSlot(blockName: name) else { continue }
            _ = gl.uniformBlockBinding!(program, index, slot)
        }

        // Textures come out of naga as `uniform sampler2D _group_G_binding_B` (named after
        // the texture's binding). Give each its own texture unit.
        var textureUnits: [Int: Int] = [:]
        let previous = gl.getParameter!(GL.currentProgram)
        _ = gl.useProgram!(program)
        let uniformCount = Int(gl.getProgramParameter!(program, GL.activeUniforms).number ?? 0)
        for index in 0..<uniformCount {
            guard let info = gl.getActiveUniform!(program, index).object,
                  Int(info.type.number ?? 0) == GL.sampler2D,
                  let name = info.name.string, let slot = Self.textureSlot(uniformName: name) else { continue }
            let unit = textureUnits.count
            textureUnits[slot] = unit
            _ = gl.uniform1i!(gl.getUniformLocation!(program, name), unit)
        }
        _ = gl.useProgram!(previous)
        return (program, textureUnits)
    }

    /// "_group_1_binding_0" -> GPULimits.uniformSlot(group: 1, binding: 0)
    static func textureSlot(uniformName: String) -> Int? {
        let parts = uniformName.split(separator: "_")
        guard parts.count == 4, parts[0] == "group", parts[2] == "binding",
              let group = Int(parts[1]), let binding = Int(parts[3]) else { return nil }
        return GPULimits.uniformSlot(group: group, binding: binding)
    }

    private func compile(_ type: Int, _ module: ShaderModule, entry: String) -> JSObject {
        guard let source = module.source.glsl[entry] else {
            fatalError("""
                Shader '\(module.label)' has no GLSL for entry point '\(entry)'. WebGL2 needs shaders \
                from .wgsl files in a target using the JynxShaders plugin, built with naga installed.
                """)
        }
        let shader = gl.createShader!(type).object!
        _ = gl.shaderSource!(shader, source)
        _ = gl.compileShader!(shader)
        if gl.getShaderParameter!(shader, GL.compileStatus).boolean != true {
            print("[Jynx GL] compiling '\(module.label)' entry '\(entry)' failed: \(gl.getShaderInfoLog!(shader).string ?? "")")
        }
        return shader
    }

    /// "jynx_g1_b2" -> GPULimits.uniformSlot(group: 1, binding: 2)
    static func uniformSlot(blockName: String) -> Int? {
        let parts = blockName.split(separator: "_")
        guard parts.count == 3, parts[0] == "jynx", parts[1].first == "g", parts[2].first == "b",
              let group = Int(parts[1].dropFirst()), let binding = Int(parts[2].dropFirst()) else { return nil }
        return GPULimits.uniformSlot(group: group, binding: binding)
    }

    // MARK: Frames

    func beginFrame(width: Int, height: Int) {
        _ = gl.bindFramebuffer!(GL.framebuffer, JSValue.null)
        _ = gl.viewport!(0, 0, width, height)
    }

    /// A texture plus a framebuffer drawing into it, for a `RenderTarget`.
    func makeRenderTarget(width: Int, height: Int) -> (texture: JSObject, framebuffer: JSObject) {
        let texture = makeTexture(width: width, height: height)
        let framebuffer = gl.createFramebuffer!().object!
        _ = gl.bindFramebuffer!(GL.framebuffer, framebuffer)
        _ = gl.framebufferTexture2D!(GL.framebuffer, GL.colorAttachment0, GL.texture2D, texture, 0)
        _ = gl.bindFramebuffer!(GL.framebuffer, JSValue.null)
        return (texture, framebuffer)
    }

    /// Gives a render target's framebuffer a depth buffer; returns the renderbuffer.
    func attachDepth(to framebuffer: JSObject, width: Int, height: Int) -> JSObject {
        let renderbuffer = gl.createRenderbuffer!().object!
        _ = gl.bindRenderbuffer!(GL.renderbuffer, renderbuffer)
        _ = gl.renderbufferStorage!(GL.renderbuffer, GL.depthComponent24, width, height)
        _ = gl.bindFramebuffer!(GL.framebuffer, framebuffer)
        _ = gl.framebufferRenderbuffer!(GL.framebuffer, GL.depthAttachment, GL.renderbuffer, renderbuffer)
        return renderbuffer
    }

    /// Starts drawing into `framebuffer` (nil: the canvas). `clear` nil keeps its contents.
    func beginRenderPass(framebuffer: JSObject?, width: Int, height: Int, clear: Color?, clearDepth: Double?) -> WebGL2Pass {
        _ = gl.bindFramebuffer!(GL.framebuffer, framebuffer.map { JSValue.object($0) } ?? .null)
        _ = gl.viewport!(0, 0, width, height)
        _ = gl.disable!(GL.scissorTest)  // the clear covers the whole target, as on WebGPU
        var mask = 0
        if let clear {
            _ = gl.clearColor!(clear.r, clear.g, clear.b, clear.a)
            mask |= GL.colorBufferBit
        }
        if let clearDepth {
            _ = gl.depthMask!(true)  // a disabled depth mask would also block the clear
            _ = gl.clearDepth!(clearDepth)
            mask |= GL.depthBufferBit
        }
        if mask != 0 { _ = gl.clear!(mask) }
        return WebGL2Pass(device: self)
    }

    /// The fixed-function state WebGPU keeps in the pipeline.
    func applyState(_ d: RenderPipelineDescriptor) {
        if let depth = d.depth {
            _ = gl.enable!(GL.depthTest)
            _ = gl.depthFunc!(depth.compare.gl)
            _ = gl.depthMask!(depth.write)
        } else {
            _ = gl.disable!(GL.depthTest)
        }
        if let (src, dst, srcAlpha, dstAlpha) = d.blend.gl {
            _ = gl.enable!(GL.blend)
            _ = gl.blendFuncSeparate!(src, dst, srcAlpha, dstAlpha)
        } else {
            _ = gl.disable!(GL.blend)
        }
        switch d.cullMode {
        case .none:
            _ = gl.disable!(GL.cullFace)
        case .back, .front:
            _ = gl.enable!(GL.cullFace)
            _ = gl.frontFace!(GL.ccw)
            _ = gl.cullFace!(d.cullMode == .back ? GL.back : GL.front)
        }
    }

    /// Points the pipeline's vertex attributes at the bound buffers.
    func bindVertexBuffers(_ layouts: [VertexBufferLayout], _ buffers: [Int: (buffer: GPUBuffer, offset: Int)]) {
        var used: Set<Int> = []
        for (slot, layout) in layouts.enumerated() {
            guard let (buffer, offset) = buffers[slot] else { continue }
            _ = gl.bindBuffer!(GL.arrayBuffer, buffer.raw)
            for attribute in layout.attributes {
                let location = attribute.location
                let f = attribute.format.gl
                used.insert(location)
                if !enabledAttributes.contains(location) { _ = gl.enableVertexAttribArray!(location) }
                if f.integer {
                    _ = gl.vertexAttribIPointer!(location, f.size, f.type, layout.stride, offset + attribute.offset)
                } else {
                    _ = gl.vertexAttribPointer!(location, f.size, f.type, f.normalized, layout.stride, offset + attribute.offset)
                }
                _ = gl.vertexAttribDivisor!(location, layout.stepMode == .instance ? 1 : 0)
            }
        }
        for location in enabledAttributes.subtracting(used) { _ = gl.disableVertexAttribArray!(location) }
        enabledAttributes = used
    }
}

/// WebGL2 has no command recording: a "pass" applies state and draws immediately.
final class WebGL2Pass {
    let device: WebGL2Device
    var pipeline: RenderPipeline?
    var vertexBuffers: [Int: (buffer: GPUBuffer, offset: Int)] = [:]
    var indexBuffer: (buffer: GPUBuffer, format: IndexFormat)?
    /// Bind groups are applied at draw time, when the pipeline's texture units are known.
    private var bindGroups: [Int: BindGroup] = [:]
    private var bindGroupsChanged = false

    init(device: WebGL2Device) { self.device = device }

    func setPipeline(_ pipeline: RenderPipeline) {
        self.pipeline = pipeline
        _ = device.gl.useProgram!(pipeline.raw)
        device.applyState(pipeline.descriptor)
        bindGroupsChanged = true
    }

    func setBindGroup(_ index: Int, _ group: BindGroup) {
        bindGroups[index] = group
        bindGroupsChanged = true
    }

    func setScissorRect(_ r: PixelRect, targetHeight: Int) {
        _ = device.gl.enable!(GL.scissorTest)
        _ = device.gl.scissor!(r.x, targetHeight - r.y - r.height, r.width, r.height)  // GL's origin is bottom-left
    }

    private func applyBindGroups(_ pipeline: RenderPipeline) {
        guard bindGroupsChanged || device.textureBindingsChanged else { return }
        let gl = device.gl
        for (index, group) in bindGroups {
            // WebGL2 has no separate samplers: textures use the group's first sampler.
            let sampler = group.entries.lazy.compactMap { e -> Sampler? in
                if case .sampler(let s) = e.resource { return s } else { return nil }
            }.first
            for entry in group.entries {
                let slot = GPULimits.uniformSlot(group: index, binding: entry.binding)
                switch entry.resource {
                case .buffer(let buffer):
                    _ = gl.bindBufferBase!(GL.uniformBuffer, slot, buffer.raw)
                case .texture(let texture):
                    guard let unit = pipeline.textureUnits[slot] else { continue }
                    _ = gl.activeTexture!(GL.texture0 + unit)
                    _ = gl.bindTexture!(GL.texture2D, texture.raw)
                    _ = gl.bindSampler!(unit, sampler.map { JSValue.object($0.raw) } ?? .null)
                case .sampler:
                    break
                }
            }
        }
        bindGroupsChanged = false
        device.textureBindingsChanged = false
    }

    func draw(vertexCount: Int, instanceCount: Int, firstVertex: Int) {
        guard let pipeline else { return }
        applyBindGroups(pipeline)
        device.bindVertexBuffers(pipeline.descriptor.vertexBuffers, vertexBuffers)
        _ = device.gl.drawArraysInstanced!(pipeline.descriptor.topology.gl, firstVertex, vertexCount, instanceCount)
    }

    func drawIndexed(indexCount: Int, instanceCount: Int, firstIndex: Int) {
        guard let pipeline, let (buffer, format) = indexBuffer else { return }
        applyBindGroups(pipeline)
        device.bindVertexBuffers(pipeline.descriptor.vertexBuffers, vertexBuffers)
        _ = device.gl.bindBuffer!(GL.elementArrayBuffer, buffer.raw)
        _ = device.gl.drawElementsInstanced!(
            pipeline.descriptor.topology.gl, indexCount, format == .uint16 ? GL.unsignedShort : GL.unsignedInt,
            firstIndex * format.size, instanceCount)
    }
}

// MARK: - Enum mapping

extension VertexFormat {
    var gl: (size: Int, type: Int, normalized: Bool, integer: Bool) {
        switch self {
        case .float32: return (1, GL.float, false, false)
        case .float32x2: return (2, GL.float, false, false)
        case .float32x3: return (3, GL.float, false, false)
        case .float32x4: return (4, GL.float, false, false)
        case .uint32: return (1, GL.unsignedInt, false, true)
        case .sint32: return (1, GL.int, false, true)
        case .unorm8x4: return (4, GL.unsignedByte, true, false)
        }
    }
}

extension BlendMode {
    /// (srcRGB, dstRGB, srcAlpha, dstAlpha) for blendFuncSeparate; nil for no blending.
    var gl: (Int, Int, Int, Int)? {
        switch self {
        case .replace: return nil
        case .alpha: return (GL.srcAlpha, GL.oneMinusSrcAlpha, GL.one, GL.oneMinusSrcAlpha)
        case .premultipliedAlpha: return (GL.one, GL.oneMinusSrcAlpha, GL.one, GL.oneMinusSrcAlpha)
        case .additive: return (GL.one, GL.one, GL.one, GL.one)
        }
    }
}

extension FilterMode {
    var gl: Int { self == .nearest ? GL.nearest : GL.linear }
}

extension AddressMode {
    var gl: Int {
        switch self {
        case .clampToEdge: return GL.clampToEdge
        case .repeat: return GL.repeatWrap
        case .mirrorRepeat: return GL.mirroredRepeat
        }
    }
}

extension CompareFunction {
    var gl: Int {
        switch self {
        case .never: return 0x0200
        case .less: return 0x0201
        case .equal: return 0x0202
        case .lessEqual: return 0x0203
        case .greater: return 0x0204
        case .notEqual: return 0x0205
        case .greaterEqual: return 0x0206
        case .always: return 0x0207
        }
    }
}

extension PrimitiveTopology {
    var gl: Int {
        switch self {
        case .pointList: return 0       // POINTS
        case .lineList: return 1        // LINES
        case .lineStrip: return 3       // LINE_STRIP
        case .triangleList: return 4    // TRIANGLES
        case .triangleStrip: return 5   // TRIANGLE_STRIP
        }
    }
}
#endif
