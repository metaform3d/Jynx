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
/// grid can have gaps between images. The pivot, `originX` / `originY`, is measured from the
/// top-left corner of each image: it is the point placed at a draw's position, and the
/// point it rotates and scales around.
///
///     // 32 x 32 frames, 8 to a row, pivot at the feet.
///     let hero = Sprite(texture: sheet, rect: Rect(x: 0, y: 0, width: 32, height: 32),
///                       originX: 16, originY: 30, columns: 8)
///     canvas.drawSprite(hero, SpriteInfo(x: 200, y: 150, index: frame))
public struct Sprite {
    /// Should hold premultiplied alpha, as `Canvas.makeImage` makes it.
    public var texture: GPUTexture
    /// Sprite 0, in the texture's pixels.
    public var rect: Rect
    /// The pivot, from the top-left corner of the sprite's rect.
    public var originX: Double
    public var originY: Double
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
    public init(texture: GPUTexture, rect: Rect? = nil, originX: Double = 0, originY: Double = 0,
                scale: Double = 1, stepX: Double? = nil, stepY: Double? = nil, columns: Int? = nil,
                filter: TextureFilter = .linear) {
        let rect = rect ?? Rect(x: 0, y: 0, width: Double(texture.width), height: Double(texture.height))
        let stepX = stepX ?? rect.width
        self.texture = texture
        self.rect = rect
        self.originX = originX
        self.originY = originY
        self.scale = scale
        self.stepX = stepX
        self.stepY = stepY ?? rect.height
        self.columns = columns ?? (stepX > 0 ? max(1, Int((Double(texture.width) - rect.x - rect.width) / stepX) + 1) : 1)
        self.filter = filter
    }

    /// Where sprite `index` is in the texture, in pixels. Negative indices count as 0.
    public func sourceRect(_ index: Int) -> Rect {
        let i = max(0, index), columns = max(1, columns)
        return Rect(x: rect.x + Double(i % columns) * stepX, y: rect.y + Double(i / columns) * stepY,
                    width: rect.width, height: rect.height)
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
