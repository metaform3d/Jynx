import JynxCore
import JynxGPU

/// How a texture is sampled when drawn bigger or smaller than its pixels.
public enum TextureFilter: Sendable {
    /// Blends neighbouring pixels: smooth, for painted or photographic art.
    case linear
    /// Takes the nearest pixel: crisp blocks, for pixel art.
    case nearest
}

/// A sprite sheet: images of equal size laid out in a grid in one texture.
///
/// Sprite 0 is `rect` (in the texture's pixels). Sprite `i` is in column `i % columns` and
/// row `i / columns`, each column `stepX` and each row `stepY` pixels on from sprite 0, so the
/// grid can have gaps between images. The pivot, `pivotX` / `pivotY`, is a fraction of each
/// image's width and height: (0, 0) is its top-left corner, (0.5, 0.5) its middle. It is the
/// point placed at a draw's position, and the point it rotates and scales around.
///
///     // 32 x 32 frames, 8 to a row, pivot at the middle of the bottom edge.
///     let hero = Sprite(texture: sheet, rect: Rect(x: 0, y: 0, width: 32, height: 32),
///                       pivotX: 0.5, pivotY: 1, columns: 8)
///     canvas.drawSprite(hero, SpriteInfo(x: 200, y: 150, index: frame))
public struct Sprite {
    /// Should hold premultiplied alpha, as `Canvas.makeImage` makes it.
    public var texture: GPUTexture
    /// The texture's alpha on the CPU, for `contains` to skip transparent pixels. Without it,
    /// the whole rect counts. `Assets.maskedImage` loads a texture with its mask.
    public var mask: AlphaMask?
    /// Sprite 0, in the texture's pixels.
    public var rect: Rect
    /// The pivot, as a fraction of the image's width and height from its top-left corner. It may
    /// be outside the image (below 0 or above 1).
    public var pivotX: Double
    public var pivotY: Double
    /// Size multiplier for every draw (on top of `SpriteInfo.scale`).
    public var scale: Double
    /// From one column (or row) of the sheet to the next, in pixels.
    public var stepX: Double
    public var stepY: Double
    /// Sprites per row.
    public var columns: Int
    public var filter: TextureFilter

    /// `rect` defaults to the whole texture (one sprite), `step` to the rect's size (images
    /// packed edge to edge), and `columns` to as many steps as fit across the texture.
    public init(texture: GPUTexture, mask: AlphaMask? = nil, rect: Rect? = nil, pivotX: Double = 0, pivotY: Double = 0,
                scale: Double = 1, stepX: Double? = nil, stepY: Double? = nil, columns: Int? = nil,
                filter: TextureFilter = .linear) {
        let rect = rect ?? Rect(x: 0, y: 0, width: Double(texture.width), height: Double(texture.height))
        let stepX = stepX ?? rect.width
        self.texture = texture
        self.mask = mask
        self.rect = rect
        self.pivotX = pivotX
        self.pivotY = pivotY
        self.scale = scale
        self.stepX = stepX
        self.stepY = stepY ?? rect.height
        self.columns = columns ?? (stepX > 0 ? max(1, Int((Double(texture.width) - rect.x - rect.width) / stepX) + 1) : 1)
        self.filter = filter
    }

    /// From the sprite's own pixels (0, 0 at the top-left of its rect) to canvas coordinates
    /// for a draw with `info`: the pivot goes to (x, y), then rotation and scale around it.
    public func transform(_ info: SpriteInfo) -> Transform2D {
        let scale = self.scale * info.scale
        return Transform2D.translation(x: info.x, y: info.y)
            .concatenating(.rotation(info.angle))
            .concatenating(.scale(x: scale, y: scale))
            .concatenating(.translation(x: -pivotX * rect.width, y: -pivotY * rect.height))
    }

    /// The axis-aligned box a draw with `info` covers, in canvas coordinates (before the
    /// canvas's own transform). Includes any transparent pixels in the sprite's rect.
    public func bounds(_ info: SpriteInfo) -> Rect {
        let t = transform(info)
        let corners = [t.apply(x: 0, y: 0), t.apply(x: rect.width, y: 0),
                       t.apply(x: rect.width, y: rect.height), t.apply(x: 0, y: rect.height)]
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let x0 = xs.min()!, y0 = ys.min()!
        return Rect(x: x0, y: y0, width: xs.max()! - x0, height: ys.max()! - y0)
    }

    /// Whether a draw with `info` covers the point (x, y) in canvas coordinates: inside the
    /// turned and scaled rect, on a pixel of image `info.index` whose alpha is at least
    /// `alphaCutoff` (0...1). Without a `mask`, every pixel of the rect counts; a cutoff of 0
    /// counts them all too.
    public func contains(x: Double, y: Double, _ info: SpriteInfo, alphaCutoff: Double = 0.5) -> Bool {
        guard let local = transform(info).inverted?.apply(x: x, y: y) else { return false }
        return Sprite.covers(local: local, source: sourceRect(info.index), mask: mask, alphaCutoff: alphaCutoff)
    }

    /// Whether a point in a sprite's own pixels (0, 0 at its top-left) is on it: inside
    /// `source`, and on a texel of `mask` at least `alphaCutoff` opaque.
    static func covers(local: (x: Double, y: Double), source: Rect, mask: AlphaMask?, alphaCutoff: Double) -> Bool {
        guard local.x >= 0, local.x < source.width, local.y >= 0, local.y < source.height else { return false }
        guard let mask, alphaCutoff > 0 else { return true }
        let texelX = Int((source.x + local.x).rounded(.down)), texelY = Int((source.y + local.y).rounded(.down))
        return mask.alpha(x: texelX, y: texelY) >= alphaCutoff
    }

    /// Where sprite `index` is in the texture, in pixels. Negative indices count as 0.
    public func sourceRect(_ index: Int) -> Rect {
        let i = max(0, index), columns = max(1, columns)
        return Rect(x: rect.x + Double(i % columns) * stepX, y: rect.y + Double(i / columns) * stepY,
                    width: rect.width, height: rect.height)
    }
}

/// A texture's alpha values kept on the CPU (one byte per pixel), so hit tests can tell
/// transparent pixels from solid ones without reading the GPU.
public struct AlphaMask: Sendable {
    public let width: Int
    public let height: Int
    /// Row by row, top to bottom.
    public let values: [UInt8]

    public init(width: Int, height: Int, values: [UInt8]) {
        precondition(values.count == width * height, "AlphaMask needs width * height values")
        self.width = width; self.height = height; self.values = values
    }

    /// The alpha of every pixel of `image`.
    public init(_ image: Image) {
        let count = image.width * image.height
        var values = [UInt8](repeating: 0, count: count)
        image.rgba.withUnsafeBufferPointer { rgba in
            for i in 0..<min(count, rgba.count / 4) { values[i] = rgba[i * 4 + 3] }
        }
        self.init(width: image.width, height: image.height, values: values)
    }

    /// Alpha at a pixel, 0...1; 0 outside the mask.
    public func alpha(x: Int, y: Int) -> Double {
        guard x >= 0, x < width, y >= 0, y < height else { return 0 }
        return Double(values[y * width + x]) / 255
    }
}

/// How to draw one sprite: where, turned and sized how, which image, and colour changes.
///
/// Colours: with the image's colour `rgb` and alpha `a`, the sprite is drawn with
/// `rgb * (1 - fade) + tint` and `a * (1 - dissolve)`. So `fade: 1, tint: .white` draws a
/// white silhouette (a hit flash), `tint` alone brightens towards a colour, and `dissolve`
/// fades the sprite out. The defaults leave the image unchanged.
public struct SpriteInfo {
    /// Where the sprite's pivot goes, in canvas coordinates.
    public var x: Double
    public var y: Double
    /// Rotation around the pivot, in radians, clockwise on screen.
    public var angle: Double
    /// Multiplies the sprite's own `scale`.
    public var scale: Double
    /// Which image of the sheet.
    public var index: Int
    /// Added to the image's colour (its alpha is ignored). Black adds nothing.
    public var tint: Color
    /// How much of the image's own colour to take away: 0 keeps it, 1 leaves only `tint`.
    public var fade: Double
    /// How transparent: 0 opaque as drawn, 1 invisible.
    public var dissolve: Double

    public init(x: Double, y: Double, angle: Double = 0, scale: Double = 1, index: Int = 0,
                tint: Color = .black, fade: Double = 0, dissolve: Double = 0) {
        self.x = x; self.y = y; self.angle = angle; self.scale = scale; self.index = index
        self.tint = tint; self.fade = fade; self.dissolve = dissolve
    }

    /// The vertex colours that give `rgb * (1 - fade) + tint` and `alpha * (1 - dissolve)`
    /// from a premultiplied texel t, as `t * multiply + add * t.a`: `multiply` and `add` are
    /// packed RGBA8, r in the lowest byte.
    var packedColors: (multiply: UInt32, add: UInt32) {
        func clamp(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
        func byte(_ v: Double) -> UInt32 { UInt32((clamp(v) * 255).rounded()) }
        let keep = 1 - clamp(dissolve)
        let colour = (1 - clamp(fade)) * keep
        let multiply = byte(colour) | byte(colour) << 8 | byte(colour) << 16 | byte(keep) << 24
        let add = byte(clamp(tint.r) * keep) | byte(clamp(tint.g) * keep) << 8 | byte(clamp(tint.b) * keep) << 16
        return (multiply, add)
    }
}
