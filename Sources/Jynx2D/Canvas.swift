import JynxCore
import JynxGPU

/// Immediate-mode 2D drawing: shapes, paths, images and text, batched into few draw calls.
///
/// Record drawing during `App.draw`, then draw it all inside a render pass:
///
///     canvas.fillRect(x: 10, y: 10, width: 100, height: 50, color: .white)
///     canvas.fillText("Hello", x: 20, y: 40, size: 18, color: .black)
///     frame.renderPass(clear: .black) { pass in canvas.render(in: pass) }
///
/// Coordinates are target pixels (the same as `PointerEvent`), origin top-left, y down,
/// changed by `translate`, `scale` and `rotate`. Edges are anti-aliased. Later drawing goes
/// on top of earlier drawing. Works in passes with or without a depth buffer (it ignores depth).
public final class Canvas: SharedCanvas {
    public var gpu: GPUContext { gpuContext }

    /// Current transform from canvas coordinates to target pixels.
    public override var transform: Transform2D {
        get { super.transform }
        set { super.transform = newValue }
    }

    // GPU resources.
    private let sampler: Sampler
    private let nearestSampler: Sampler
    private let uniforms: GPUBuffer
    /// Index 0: for passes without depth; 1: with depth.
    private var pipelines: [RenderPipeline?] = [nil, nil]
    private var uniformGroups: [BindGroup?] = [nil, nil]
    private final class TextureGroup {
        weak var texture: GPUTexture?
        let group: BindGroup
        init(texture: GPUTexture, group: BindGroup) { self.texture = texture; self.group = group }
    }
    private struct TextureKey: Hashable {
        let texture: ObjectIdentifier
        let filter: TextureFilter
    }
    private var textureGroups: [[TextureKey: TextureGroup]] = [[:], [:]]
    private var vertexBuffer: GPUBuffer
    private var indexBuffer: GPUBuffer
    /// Several `render` calls in one frame append to the buffers: writes all land before the
    /// frame's drawing, so a later render must not overwrite what an earlier one drew from.
    private var frame = -1
    private var vertexOffset = 0
    private var indexOffset = 0
    /// Buffers and textures this frame drew with, kept until the next frame is under way.
    private var keepAlive: [AnyObject] = []

    public init(gpu: GPUContext) {
        sampler = gpu.makeSampler(SamplerDescriptor(magFilter: .linear, minFilter: .linear))
        nearestSampler = gpu.makeSampler(SamplerDescriptor(magFilter: .nearest, minFilter: .nearest))
        uniforms = gpu.makeBuffer(size: 16, usage: [.uniform, .copyDst], label: "canvas uniforms")
        vertexBuffer = gpu.makeBuffer(size: 1 << 16, usage: [.vertex, .copyDst], label: "canvas vertices")
        indexBuffer = gpu.makeBuffer(size: 1 << 15, usage: [.index, .copyDst], label: "canvas indices")
        super.init(gpuContext: gpu)
    }

    /// Whether anything has been drawn since the last `render`.
    package var hasRecording: Bool { !batches.isEmpty }

    // MARK: Rendering

    /// Draws everything recorded since the last `render`, then starts a new recording.
    public func render(in pass: RenderPass) {
        defer {
            mesh.removeAll()
            batches.removeAll(keepingCapacity: true)
        }
        if gpu.frameIndex != frame {
            frame = gpu.frameIndex
            vertexOffset = 0
            indexOffset = 0
            keepAlive.removeAll()
        }
        let drawn = batches.filter { $0.indexCount > 0 && $0.scissor.map { $0.width > 0 && $0.height > 0 } ?? true }
        guard !drawn.isEmpty else { return }

        // Upload, growing the buffers if needed.
        let vertexBytes = mesh.vertices.count * MemoryLayout<CanvasVertex>.stride
        let indexBytes = mesh.indices.count * 4
        if vertexOffset + vertexBytes > vertexBuffer.size {
            keepAlive.append(vertexBuffer)
            vertexBuffer = gpu.makeBuffer(size: max(vertexBuffer.size * 2, vertexBytes * 2), usage: [.vertex, .copyDst], label: "canvas vertices")
            vertexOffset = 0
        }
        if indexOffset + indexBytes > indexBuffer.size {
            keepAlive.append(indexBuffer)
            indexBuffer = gpu.makeBuffer(size: max(indexBuffer.size * 2, indexBytes * 2), usage: [.index, .copyDst], label: "canvas indices")
            indexOffset = 0
        }
        mesh.vertices.withUnsafeBytes { gpu.write(bytes: $0, to: vertexBuffer, offset: vertexOffset) }
        mesh.indices.withUnsafeBytes { gpu.write(bytes: $0, to: indexBuffer, offset: indexOffset) }
        gpu.write([Float(pass.width), Float(pass.height), 0, 0], to: uniforms)

        let variant = pass.hasDepth ? 1 : 0
        let pipeline = self.pipeline(variant)
        pass.setPipeline(pipeline)
        pass.setBindGroup(0, uniformGroups[variant]!)
        pass.setVertexBuffer(0, vertexBuffer, offset: vertexOffset)
        pass.setIndexBuffer(indexBuffer, format: .uint32)
        let full = PixelRect(x: 0, y: 0, width: pass.width, height: pass.height)
        var scissor: PixelRect? = nil
        var bound: (texture: GPUTexture, filter: TextureFilter)? = nil
        for batch in drawn {
            if bound?.texture !== batch.texture || bound?.filter != batch.filter {
                pass.setBindGroup(1, textureGroup(batch.texture, filter: batch.filter, variant: variant, pipeline: pipeline))
                bound = (batch.texture, batch.filter)
                keepAlive.append(batch.texture)
            }
            if batch.scissor != scissor {
                pass.setScissorRect(batch.scissor ?? full)
                scissor = batch.scissor
            }
            pass.drawIndexed(indexCount: batch.indexCount, firstIndex: indexOffset / 4 + batch.firstIndex)
        }
        if scissor != nil { pass.setScissorRect(full) }  // leave the pass unclipped for whatever comes next
        vertexOffset += vertexBytes
        indexOffset += indexBytes
    }

    private func pipeline(_ variant: Int) -> RenderPipeline {
        if let pipeline = pipelines[variant] { return pipeline }
        let pipeline = gpu.makeRenderPipeline(RenderPipelineDescriptor(
            label: "canvas",
            module: gpu.makeShaderModule(.canvas, label: "canvas"),
            vertexBuffers: [VertexBufferLayout(stride: MemoryLayout<CanvasVertex>.stride, attributes: [
                VertexAttribute(format: .float32x2, offset: 0, location: 0),
                VertexAttribute(format: .float32x2, offset: 8, location: 1),
                VertexAttribute(format: .unorm8x4, offset: 16, location: 2),
                VertexAttribute(format: .unorm8x4, offset: 20, location: 3),
            ])],
            colorFormat: gpu.surfaceFormat,
            depth: variant == 1 ? DepthState(compare: .always, write: false) : nil,
            blend: .premultipliedAlpha
        ))
        pipelines[variant] = pipeline
        // Each pipeline has its own bind group layouts (derived from the shader), so its own groups.
        uniformGroups[variant] = gpu.makeBindGroup(pipeline: pipeline, group: 0, entries: [.buffer(0, uniforms)])
        return pipeline
    }

    private func textureGroup(_ texture: GPUTexture, filter: TextureFilter, variant: Int, pipeline: RenderPipeline) -> BindGroup {
        let id = TextureKey(texture: ObjectIdentifier(texture), filter: filter)
        if let cached = textureGroups[variant][id], cached.texture === texture { return cached.group }
        if textureGroups[variant].count > 64 {
            textureGroups[variant] = textureGroups[variant].filter { $0.value.texture != nil }  // textures since freed
        }
        let group = gpu.makeBindGroup(pipeline: pipeline, group: 1,
                                      entries: [.texture(0, texture), .sampler(1, filter == .nearest ? nearestSampler : sampler)])
        textureGroups[variant][id] = TextureGroup(texture: texture, group: group)
        return group
    }
}

/// Finished triangles, ready to be drawn anywhere: see `SharedCanvas.recording`.
package struct CanvasRecording {
    /// Triangles in a row that need the same GPU state.
    struct Batch {
        let texture: GPUTexture
        let filter: TextureFilter
        let scissor: PixelRect?
        let firstIndex: Int
        var indexCount: Int
    }
    var mesh = Mesh()
    var batches: [Batch] = []

    package init() {}

    init(mesh: Mesh, batches: [Batch]) {
        self.mesh = mesh
        self.batches = batches
    }

    package func isSame(as other: CanvasRecording) -> Bool {
        mesh.indices == other.mesh.indices
            && mesh.vertices.elementsEqual(other.mesh.vertices) {
                $0.x == $1.x && $0.y == $1.y && $0.u == $1.u && $0.v == $1.v && $0.color == $1.color && $0.add == $1.add
            }
            && batches.elementsEqual(other.batches) { $0.texture === $1.texture && $0.filter == $1.filter && $0.scissor == $1.scissor }
    }
}

/// The drawing half of a `Canvas`: shapes, paths, images and text, with a transform and a clip.
/// It records; showing the result is up to whoever owns the canvas, so what is given one of
/// these can only draw. See `Canvas` for coordinates and order.
public class SharedCanvas {
    fileprivate let gpuContext: GPUContext

    /// Current transform from canvas coordinates to target pixels. Change it with `translate`,
    /// `scale`, `rotate` and `apply`.
    public fileprivate(set) var transform = Transform2D.identity
    /// Current clip rectangle in target pixels, if any.
    public private(set) var clipRect: Rect?
    private var stack: [(Transform2D, Rect?)] = []

    // Recording.
    fileprivate var mesh = Mesh()
    fileprivate typealias Batch = CanvasRecording.Batch
    fileprivate var batches: [Batch] = []
    private let atlas: GlyphAtlas

    fileprivate init(gpuContext: GPUContext) {
        self.gpuContext = gpuContext
        atlas = GlyphAtlas(gpu: gpuContext)
    }

    // MARK: State

    /// Saves the transform and clip; `restore()` brings them back.
    public func save() {
        stack.append((transform, clipRect))
    }

    public func restore() {
        guard let (t, clip) = stack.popLast() else { return }
        transform = t
        clipRect = clip
    }

    /// Runs `body` between `save()` and `restore()`.
    public func withState(_ body: () -> Void) {
        save()
        body()
        restore()
    }

    public func translate(x: Double, y: Double) {
        transform = transform.concatenating(.translation(x: x, y: y))
    }

    public func scale(x: Double, y: Double) {
        transform = transform.concatenating(.scale(x: x, y: y))
    }

    public func scale(_ s: Double) {
        scale(x: s, y: s)
    }

    /// Applies `t` before the current transform.
    public func apply(_ t: Transform2D) {
        transform = transform.concatenating(t)
    }

    /// Rotates clockwise on screen by `radians`.
    public func rotate(_ radians: Double) {
        transform = transform.concatenating(.rotation(radians))
    }

    /// Limits drawing to a rectangle (intersected with the current clip). Under rotation the
    /// clip is the rectangle's bounding box, since clipping uses the GPU's scissor rectangle.
    public func clip(x: Double, y: Double, width: Double, height: Double) {
        let corners = [transform.point(x, y), transform.point(x + width, y),
                       transform.point(x + width, y + height), transform.point(x, y + height)]
        let x0 = Double(corners.map(\.x).min()!), x1 = Double(corners.map(\.x).max()!)
        let y0 = Double(corners.map(\.y).min()!), y1 = Double(corners.map(\.y).max()!)
        let rect = Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        clipRect = clipRect.map { $0.intersection(rect) } ?? rect
    }

    // MARK: Shapes

    public func fillRect(x: Double, y: Double, width: Double, height: Double, color: Color) {
        fillPolygon([transform.point(x, y), transform.point(x + width, y),
                     transform.point(x + width, y + height), transform.point(x, y + height)], color: color)
    }

    /// The outline is centred on the rectangle's edges.
    public func strokeRect(x: Double, y: Double, width: Double, height: Double, color: Color, lineWidth: Double = 1) {
        stroke(Path { $0.addRect(Rect(x: x, y: y, width: width, height: height)) }, color: color, lineWidth: lineWidth)
    }

    public func fillRoundedRect(x: Double, y: Double, width: Double, height: Double, radius: Double, color: Color) {
        fill(Path { $0.addRoundedRect(Rect(x: x, y: y, width: width, height: height), radius: radius) }, color: color)
    }

    public func strokeRoundedRect(x: Double, y: Double, width: Double, height: Double, radius: Double, color: Color, lineWidth: Double = 1) {
        stroke(Path { $0.addRoundedRect(Rect(x: x, y: y, width: width, height: height), radius: radius) },
               color: color, lineWidth: lineWidth)
    }

    public func fillCircle(x: Double, y: Double, radius: Double, color: Color) {
        fill(Path { $0.addCircle(centerX: x, centerY: y, radius: radius) }, color: color)
    }

    public func strokeCircle(x: Double, y: Double, radius: Double, color: Color, lineWidth: Double = 1) {
        stroke(Path { $0.addCircle(centerX: x, centerY: y, radius: radius) }, color: color, lineWidth: lineWidth)
    }

    public func fillEllipse(x: Double, y: Double, radiusX: Double, radiusY: Double, color: Color) {
        fill(Path { $0.addEllipse(centerX: x, centerY: y, radiusX: radiusX, radiusY: radiusY) }, color: color)
    }

    public func drawLine(x0: Double, y0: Double, x1: Double, y1: Double, color: Color, lineWidth: Double = 1, cap: LineCap = .butt) {
        guard let uv = solidBatch(color) else { return }
        mesh.strokePolyline([transform.point(x0, y0), transform.point(x1, y1)], closed: false,
                            width: Float(lineWidth * transform.lengthScale), cap: cap, color: packPremultiplied(color), uv: uv)
        endShape()
    }

    /// Fills each subpath of `path` (subpaths are closed automatically).
    public func fill(_ path: Path, color: Color) {
        for subpath in path.flatten(transform) where subpath.points.count >= 3 {
            fillPolygon(subpath.points, color: color)
        }
    }

    public func stroke(_ path: Path, color: Color, lineWidth: Double = 1, cap: LineCap = .butt) {
        guard let uv = solidBatch(color) else { return }
        let width = Float(lineWidth * transform.lengthScale), packed = packPremultiplied(color)
        for subpath in path.flatten(transform) {
            mesh.strokePolyline(subpath.points, closed: subpath.closed, width: width, cap: cap, color: packed, uv: uv)
        }
        endShape()
    }

    private func fillPolygon(_ points: [Vec2], color: Color) {
        guard let uv = solidBatch(color) else { return }
        mesh.fillPolygon(points, color: packPremultiplied(color), uv: uv)
        endShape()
    }

    // MARK: Images

    /// Draws `texture` (or its `source` pixel rectangle) into a rectangle. The texture must
    /// hold premultiplied alpha; `Canvas.makeImage` prepares ordinary RGBA pixels that way.
    /// `tint` multiplies the image: `.white` draws it unchanged, `.white.opacity(0.5)` half transparent.
    public func drawImage(_ texture: GPUTexture, x: Double, y: Double, width: Double, height: Double,
                          source: PixelRect? = nil, tint: Color = .white, filter: TextureFilter = .linear) {
        guard tint.a > 0 else { return }
        let src = source ?? PixelRect(x: 0, y: 0, width: texture.width, height: texture.height)
        let (uv0, uv1) = uvs(texture, Rect(x: Double(src.x), y: Double(src.y), width: Double(src.width), height: Double(src.height)))
        useBatch(texture, filter: filter)
        mesh.texturedQuad(
            (transform.point(x, y), transform.point(x + width, y), transform.point(x + width, y + height), transform.point(x, y + height)),
            uv0: uv0, uv1: uv1, color: packPremultiplied(tint))
        endShape()
    }

    /// Draws one image of `sprite`'s sheet: see `Sprite` and `SpriteInfo`.
    public func drawSprite(_ sprite: Sprite, _ info: SpriteInfo) {
        let scale = sprite.scale * info.scale
        guard info.dissolve < 1, scale != 0, scale.isFinite else { return }
        let source = sprite.sourceRect(info.index)
        let (uv0, uv1) = uvs(sprite.texture, source)
        let t = transform.concatenating(sprite.transform(info))
        let x0 = 0.0, y0 = 0.0, x1 = source.width, y1 = source.height
        let colors = info.packedColors
        useBatch(sprite.texture, filter: sprite.filter)
        mesh.texturedQuad((t.point(x0, y0), t.point(x1, y0), t.point(x1, y1), t.point(x0, y1)),
                          uv0: uv0, uv1: uv1, color: colors.multiply, add: colors.add)
        endShape()
    }

    /// Draws one image of `sprite`'s sheet with its pivot at (x, y): see `SpriteInfo`.
    public func drawSprite(_ sprite: Sprite, x: Double, y: Double, angle: Double = 0, scale: Double = 1, index: Int = 0,
                           tint: Color = .black, fade: Double = 0, dissolve: Double = 0) {
        drawSprite(sprite, SpriteInfo(x: x, y: y, angle: angle, scale: scale, index: index,
                                      tint: tint, fade: fade, dissolve: dissolve))
    }

    /// Texture coordinates of a pixel rectangle of `texture`.
    private func uvs(_ texture: GPUTexture, _ source: Rect) -> (Vec2, Vec2) {
        let size = Vec2(Float(texture.width), Float(texture.height))
        var uv0 = Vec2(Float(source.x), Float(source.y)) / size
        var uv1 = Vec2(Float(source.maxX), Float(source.maxY)) / size
        if texture.isFlipped {  // a WebGL2 render target: rows bottom-up
            uv0.y = 1 - uv0.y
            uv1.y = 1 - uv1.y
        }
        return (uv0, uv1)
    }

    /// A texture for `drawImage` from RGBA pixels (4 bytes each, straight alpha, rows top to bottom).
    public func makeImage(width: Int, height: Int, rgba: [UInt8], label: String = "image") -> GPUTexture {
        gpuContext.makeImage(Image(width: width, height: height, rgba: rgba), label: label)
    }

    // MARK: Text

    /// Draws text with its left end (or centre, or right end: `align`) at x, and `baseline` at y.
    /// "\n" starts a new line.
    public func fillText(_ text: String, x: Double, y: Double, size: Double = 16, color: Color = .black,
                         font: Font = .default, align: TextAlign = .left, baseline: TextBaseline = .alphabetic) {
        guard size > 0, color.a > 0, !text.isEmpty else { return }
        let metrics = font.metrics(size: size)
        var lineY: Double
        switch baseline {
        case .alphabetic: lineY = y
        case .top: lineY = y + metrics.ascent
        case .middle: lineY = y + (metrics.ascent - metrics.descent) / 2
        case .bottom: lineY = y - metrics.descent
        }

        let scale = transform.lengthScale
        let quarterPixels = Int32((size * scale * 4).rounded())
        guard quarterPixels > 0 else { return }
        let unitsToCanvas = size / Double(font.unitsPerEm)
        let packed = packPremultiplied(color)
        let snap = transform.isAxisAligned

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            defer { lineY += metrics.lineHeight }
            let scalars = line.unicodeScalars
            var penX = x
            switch align {
            case .left: break
            case .center: penX -= font.lineWidth(scalars, size: size) / 2
            case .right: penX -= font.lineWidth(scalars, size: size)
            }
            var pen: Int32 = 0  // font units from penX
            var previous: Int32 = -1
            for scalar in scalars {
                let g = font.glyph(for: scalar)
                if previous >= 0 { pen += font.kerning(previous, g) }
                previous = g
                defer { pen += font.advance(g) }
                let gx = penX + Double(pen) * unitsToCanvas

                if snap {
                    // Whole pixels vertically, quarter pixels horizontally: crisp and evenly spaced.
                    let p = transform.apply(x: gx, y: lineY)
                    let ix = p.x.rounded(.down)
                    let subpixel = UInt8(min(3, Int((p.x - ix) * 4)))
                    guard let glyph = atlas.glyph(font, g, quarterPixels: quarterPixels, subpixel: subpixel) else { continue }
                    let x0 = Float(ix) + Float(glyph.x), y0 = Float(p.y.rounded()) + Float(glyph.y)
                    let x1 = x0 + Float(glyph.width), y1 = y0 + Float(glyph.height)
                    useBatch(atlas.pages[glyph.page].texture, filter: .linear)
                    mesh.texturedQuad((Vec2(x0, y0), Vec2(x1, y0), Vec2(x1, y1), Vec2(x0, y1)),
                                      uv0: glyph.uv0, uv1: glyph.uv1, color: packed)
                } else {
                    // Rotated or skewed: place the glyph's quad in canvas space and transform it.
                    guard let glyph = atlas.glyph(font, g, quarterPixels: quarterPixels, subpixel: 0) else { continue }
                    let x0 = gx + Double(glyph.x) / scale, y0 = lineY + Double(glyph.y) / scale
                    let x1 = x0 + Double(glyph.width) / scale, y1 = y0 + Double(glyph.height) / scale
                    useBatch(atlas.pages[glyph.page].texture, filter: .linear)
                    mesh.texturedQuad((transform.point(x0, y0), transform.point(x1, y0), transform.point(x1, y1), transform.point(x0, y1)),
                                      uv0: glyph.uv0, uv1: glyph.uv1, color: packed)
                }
                endShape()
            }
        }
    }

    /// Width of the widest line, and the font's vertical metrics, at `size`.
    public func measureText(_ text: String, size: Double = 16, font: Font = .default) -> TextMetrics {
        let m = font.metrics(size: size)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        return TextMetrics(width: font.width(of: text, size: size), ascent: m.ascent, descent: m.descent,
                           lineHeight: m.lineHeight, height: m.ascent + m.descent + Double(lines - 1) * m.lineHeight)
    }

    // MARK: Batching

    private var currentScissor: PixelRect? {
        guard let clip = clipRect else { return nil }
        let x0 = Int(clip.x.rounded(.down)), y0 = Int(clip.y.rounded(.down))
        return PixelRect(x: x0, y: y0, width: max(0, Int(clip.maxX.rounded(.up)) - x0), height: max(0, Int(clip.maxY.rounded(.up)) - y0))
    }

    /// Continues the last batch if it uses `texture`, `filter` and the current clip, else starts one.
    private func useBatch(_ texture: GPUTexture, filter: TextureFilter) {
        let scissor = currentScissor
        if let last = batches.last, last.texture === texture, last.filter == filter, last.scissor == scissor { return }
        batches.append(Batch(texture: texture, filter: filter, scissor: scissor, firstIndex: mesh.indices.count, indexCount: 0))
    }

    /// Picks a batch for a solid shape and returns the white texel to draw it with.
    private func solidBatch(_ color: Color) -> Vec2? {
        guard color.a > 0 else { return nil }
        if let last = batches.last, let page = atlas.pages.first(where: { $0.texture === last.texture }) {
            useBatch(page.texture, filter: last.filter)  // stays in the current batch unless the clip changed
            return page.whiteUV
        }
        let page = atlas.pages[atlas.pages.count - 1]
        useBatch(page.texture, filter: .linear)
        return page.whiteUV
    }

    private func endShape() {
        batches[batches.count - 1].indexCount = mesh.indices.count - batches[batches.count - 1].firstIndex
    }

    /// Runs `draw` with the given transform and clip. Whatever it does with `save` and
    /// `restore`, the state after is as before.
    package func record(transform: Transform2D, clip: PixelRect?, _ draw: () -> Void) {
        let old = (self.transform, clipRect, stack)
        self.transform = transform
        clipRect = clip.map { Rect(x: Double($0.x), y: Double($0.y), width: Double($0.width), height: Double($0.height)) }
        stack = []
        draw()
        (self.transform, clipRect, stack) = old
    }

    /// Changes when the glyphs in earlier recordings are gone.
    package var glyphGeneration: Int { atlas.generation }

    /// What `draw` draws, kept apart instead of added to the canvas.
    package func recording(transform: Transform2D, _ draw: () -> Void) -> CanvasRecording {
        let (oldMesh, oldBatches) = (mesh, batches)
        (mesh, batches) = (Mesh(), [])
        record(transform: transform, clip: nil, draw)
        defer { (mesh, batches) = (oldMesh, oldBatches) }
        return CanvasRecording(mesh: mesh, batches: batches)
    }

    /// Adds a recording, moved by whole pixels.
    package func add(_ recording: CanvasRecording, x: Int, y: Int, clip: PixelRect?) {
        let firstIndex = mesh.indices.count
        mesh.append(recording.mesh, dx: Float(x), dy: Float(y))
        for batch in recording.batches {
            var scissor = batch.scissor.map { PixelRect(x: $0.x + x, y: $0.y + y, width: $0.width, height: $0.height) }
            if let clip { scissor = scissor?.intersection(clip) ?? clip }
            if let last = batches.last, last.texture === batch.texture, last.filter == batch.filter, last.scissor == scissor {
                batches[batches.count - 1].indexCount += batch.indexCount
            } else {
                batches.append(Batch(texture: batch.texture, filter: batch.filter, scissor: scissor,
                                     firstIndex: firstIndex + batch.firstIndex, indexCount: batch.indexCount))
            }
        }
    }
}

/// Size of a piece of text, in canvas units.
public struct TextMetrics: Sendable {
    /// Width of the widest line.
    public var width: Double
    public var ascent: Double
    public var descent: Double
    public var lineHeight: Double
    /// From the top of the first line's ascent to the bottom of the last line's descent.
    public var height: Double
}
