// Backend-neutral GPU types. They mirror WebGPU so each backend is a thin translation.
//
// Each platform (Native/, Web/) defines the same set of classes with the same public API:
//   GPUContext, GPUFrame, RenderPass, ShaderModule, GPUBuffer, GPUTexture, Sampler,
//   RenderPipeline, BindGroup
// Only one platform is compiled, chosen by #if os(...). On the web, GPUContext picks
// WebGPU when the browser offers it and WebGL2 otherwise.
//
// The API is held to what WebGL2 can do (wgpu's "downlevel WebGL2" subset):
// no compute, no storage buffers, no buffer mapping, at most `GPULimits` bindings.

import JynxCore

public enum GPUError: Error, CustomStringConvertible {
    case unavailable(String)

    public var description: String {
        switch self {
        case .unavailable(let message): return "GPU unavailable: \(message)"
        }
    }
}

public enum TextureFormat: Sendable {
    case bgra8Unorm, rgba8Unorm, bgra8UnormSrgb, rgba8UnormSrgb, depth24Plus, depth32Float
}

public enum VertexFormat: Sendable {
    case float32, float32x2, float32x3, float32x4, uint32, sint32, unorm8x4
}

public enum VertexStepMode: Sendable {
    case vertex, instance
}

public enum PrimitiveTopology: Sendable {
    case pointList, lineList, lineStrip, triangleList, triangleStrip
}

public enum IndexFormat: Sendable {
    case uint16, uint32

    var size: Int { self == .uint16 ? 2 : 4 }
}

public enum CullMode: Sendable {
    /// Draw both sides.
    case none
    /// Skip triangles facing away; front faces wind counter-clockwise.
    case back
    case front
}

public enum CompareFunction: Sendable {
    case never, less, equal, lessEqual, greater, notEqual, greaterEqual, always
}

/// Depth testing for a pipeline. Use it in passes that clear depth:
/// `frame.renderPass(clear: ..., clearDepth: 1) { ... }`. The depth buffer itself is
/// created and resized by `GPUContext` (format `GPUContext.depthFormat`).
public struct DepthState: Sendable {
    public var compare: CompareFunction
    public var write: Bool

    public init(compare: CompareFunction = .less, write: Bool = true) {
        self.compare = compare; self.write = write
    }
}

/// Bit values are the WebGPU spec's GPUBufferUsage values, which wgpu-native shares.
/// Storage and mapping usages are left out: WebGL2 has no equivalent.
/// A buffer is either an index buffer or not; WebGL2 can't rebind index buffers to other uses.
public struct BufferUsage: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let copySrc  = BufferUsage(rawValue: 0x0004)
    public static let copyDst  = BufferUsage(rawValue: 0x0008)
    public static let index    = BufferUsage(rawValue: 0x0010)
    public static let vertex   = BufferUsage(rawValue: 0x0020)
    public static let uniform  = BufferUsage(rawValue: 0x0040)
}

/// Limits every backend enforces, so code that works on one works on all.
public enum GPULimits {
    /// Bind groups usable by one pipeline (`@group(0)` ... `@group(2)`).
    public static let maxBindGroups = 3
    /// Bindings per group (`@binding(0)` ... `@binding(7)`).
    public static let maxBindingsPerGroup = 8

    /// WebGL2 has one flat list of uniform-buffer slots; group/binding map onto it.
    static func uniformSlot(group: Int, binding: Int) -> Int {
        precondition((0..<maxBindGroups).contains(group), "bind group \(group) is out of range 0..<\(maxBindGroups)")
        precondition((0..<maxBindingsPerGroup).contains(binding), "binding \(binding) is out of range 0..<\(maxBindingsPerGroup)")
        return group * maxBindingsPerGroup + binding
    }
}

/// A shader: WGSL source, plus GLSL ES 3.00 for WebGL2 (one per entry point).
///
/// Put shaders in `.wgsl` files in a target that uses the `JynxShaders` plugin: it generates
/// `ShaderSource.<fileName>` with the GLSL filled in by naga. Hand-written WGSL strings work
/// too, but only on WebGPU and native.
public struct ShaderSource: Sendable {
    public var wgsl: String
    /// Entry point name -> GLSL ES 3.00 source.
    public var glsl: [String: String]

    public init(wgsl: String, glsl: [String: String] = [:]) {
        self.wgsl = wgsl
        self.glsl = glsl
    }
}

public struct VertexAttribute: Sendable {
    public var format: VertexFormat
    public var offset: Int
    public var location: Int

    public init(format: VertexFormat, offset: Int, location: Int) {
        self.format = format; self.offset = offset; self.location = location
    }
}

public struct VertexBufferLayout: Sendable {
    public var stride: Int
    public var stepMode: VertexStepMode
    public var attributes: [VertexAttribute]

    public init(stride: Int, stepMode: VertexStepMode = .vertex, attributes: [VertexAttribute]) {
        self.stride = stride; self.stepMode = stepMode; self.attributes = attributes
    }
}

public struct RenderPipelineDescriptor {
    public var label: String
    public var module: ShaderModule
    public var vertexEntry: String
    public var fragmentEntry: String
    public var vertexBuffers: [VertexBufferLayout]
    public var colorFormat: TextureFormat
    public var topology: PrimitiveTopology
    public var cullMode: CullMode
    /// nil: no depth test (2D). Set it for 3D, and draw in passes with `clearDepth`.
    /// A pipeline must match the pass: with `depth` only in passes with `clearDepth`, and
    /// without it only in passes without.
    public var depth: DepthState?
    public var blend: BlendMode

    public init(
        label: String = "",
        module: ShaderModule,
        vertexEntry: String = "vs_main",
        fragmentEntry: String = "fs_main",
        vertexBuffers: [VertexBufferLayout] = [],
        colorFormat: TextureFormat,
        topology: PrimitiveTopology = .triangleList,
        cullMode: CullMode = .none,
        depth: DepthState? = nil,
        blend: BlendMode = .replace
    ) {
        self.label = label; self.module = module
        self.vertexEntry = vertexEntry; self.fragmentEntry = fragmentEntry
        self.vertexBuffers = vertexBuffers; self.colorFormat = colorFormat; self.topology = topology
        self.cullMode = cullMode; self.depth = depth; self.blend = blend
    }
}

/// One binding in a bind group: a uniform buffer, a texture or a sampler.
///
/// WebGL2 has no separate samplers: each texture is sampled with the first sampler in its
/// bind group, so keep a texture and the sampler used with it in the same group.
public struct BindGroupEntry {
    public enum Resource {
        case buffer(GPUBuffer)
        case texture(GPUTexture)
        case sampler(Sampler)
    }

    public let binding: Int
    public let resource: Resource

    public static func buffer(_ binding: Int, _ buffer: GPUBuffer) -> BindGroupEntry {
        BindGroupEntry(binding: binding, resource: .buffer(buffer))
    }

    public static func texture(_ binding: Int, _ texture: GPUTexture) -> BindGroupEntry {
        BindGroupEntry(binding: binding, resource: .texture(texture))
    }

    public static func sampler(_ binding: Int, _ sampler: Sampler) -> BindGroupEntry {
        BindGroupEntry(binding: binding, resource: .sampler(sampler))
    }
}

/// How a pipeline's output combines with what is already in the target.
public enum BlendMode: Sendable {
    /// Overwrite (no blending).
    case replace
    /// Straight (non-premultiplied) alpha: `src * a + dst * (1 - a)`.
    case alpha
    /// Premultiplied alpha: `src + dst * (1 - a)`.
    case premultipliedAlpha
    /// `src + dst`.
    case additive
}

public enum FilterMode: Sendable {
    case nearest, linear
}

public enum AddressMode: Sendable {
    case clampToEdge, `repeat`, mirrorRepeat
}

/// How a texture is read. No mipmaps yet, so `minFilter` applies at every size.
public struct SamplerDescriptor: Sendable {
    public var magFilter: FilterMode
    public var minFilter: FilterMode
    public var addressModeU: AddressMode
    public var addressModeV: AddressMode

    public init(
        magFilter: FilterMode = .linear, minFilter: FilterMode = .linear,
        addressModeU: AddressMode = .clampToEdge, addressModeV: AddressMode = .clampToEdge
    ) {
        self.magFilter = magFilter; self.minFilter = minFilter
        self.addressModeU = addressModeU; self.addressModeV = addressModeV
    }
}

/// A pixel rectangle, origin top-left.
public struct PixelRect: Hashable, Sendable {
    public var x, y, width, height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    /// The overlap of the two; empty (at this rect's corner) if they don't overlap.
    public func intersection(_ other: PixelRect) -> PixelRect {
        let x0 = max(x, other.x), y0 = max(y, other.y)
        let x1 = min(x + width, other.x + other.width), y1 = min(y + height, other.y + other.height)
        guard x1 > x0, y1 > y0 else { return PixelRect(x: x, y: y, width: 0, height: 0) }
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// This rect limited to `0..<width, 0..<height`; empty if it lies outside.
    public func clamped(width w: Int, height h: Int) -> PixelRect {
        let x0 = min(max(x, 0), w), y0 = min(max(y, 0), h)
        let x1 = min(max(x + width, x0), w), y1 = min(max(y + height, y0), h)
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

// Conveniences built only on the API every backend provides.
extension GPUContext {
    /// Format of the depth buffer `GPUContext` manages for passes with `clearDepth`.
    public static var depthFormat: TextureFormat { .depth24Plus }

    /// WGSL only: works natively and on WebGPU, not on WebGL2.
    public func makeShaderModule(wgsl: String, label: String = "") -> ShaderModule {
        makeShaderModule(ShaderSource(wgsl: wgsl), label: label)
    }

    /// Creates a buffer and fills it. Adds `.copyDst` to the usage.
    public func makeBuffer<T: BitwiseCopyable>(contents: [T], usage: BufferUsage, label: String = "") -> GPUBuffer {
        let buffer = makeBuffer(size: contents.count * MemoryLayout<T>.stride, usage: usage.union(.copyDst), label: label)
        write(contents, to: buffer)
        return buffer
    }

    /// Copies `values` into `buffer` before the next submitted frame.
    public func write<T: BitwiseCopyable>(_ values: [T], to buffer: GPUBuffer, offset: Int = 0) {
        values.withUnsafeBytes { write(bytes: $0, to: buffer, offset: offset) }
    }

    /// Creates an `.rgba8Unorm` texture and fills it with `pixels` (4 bytes a pixel, rows top to bottom).
    public func makeTexture(width: Int, height: Int, pixels: [UInt8], label: String = "") -> GPUTexture {
        let texture = makeTexture(width: width, height: height, label: label)
        write(pixels: pixels, to: texture, region: PixelRect(x: 0, y: 0, width: width, height: height))
        return texture
    }

    /// Copies RGBA8 pixels (4 bytes each, rows top to bottom, no padding) into part of `texture`.
    public func write(pixels: [UInt8], to texture: GPUTexture, region: PixelRect) {
        precondition(pixels.count >= region.width * region.height * 4, "not enough pixels for the region")
        precondition(region.x >= 0 && region.y >= 0 && region.x + region.width <= texture.width
                     && region.y + region.height <= texture.height, "region outside the texture")
        guard region.width > 0, region.height > 0 else { return }
        pixels.withUnsafeBytes { write(pixelBytes: $0, to: texture, region: region) }
    }
}
