import JynxCore
import JynxGPU

/// Rendered glyphs packed into RGBA textures ("pages"). Each page also holds a small white
/// block, so solid shapes can be drawn with the same texture as the text around them.
/// Glyph pixels are premultiplied white: (c, c, c, c) for coverage c.
final class GlyphAtlas {
    struct Key: Hashable {
        let font: ObjectIdentifier
        let glyph: Int32
        let quarterPixels: Int32  // size in 1/4 pixels
        let subpixel: UInt8       // horizontal shift in 1/4 pixels
    }

    struct Glyph {
        let page: Int
        /// Bitmap offset from the pen position (y down), including the 1-pixel transparent border.
        let x, y: Int
        let width, height: Int
        let uv0, uv1: Vec2
    }

    final class Page {
        let texture: GPUTexture
        var shelves: [(y: Int, height: Int, x: Int)] = []
        var nextY = 0
        let whiteUV: Vec2

        init(gpu: GPUContext, size: Int) {
            texture = gpu.makeTexture(width: size, height: size, label: "glyph atlas")
            gpu.write(pixels: [UInt8](repeating: 255, count: 4 * 4 * 4), to: texture, region: PixelRect(x: 0, y: 0, width: 4, height: 4))
            whiteUV = Vec2(2, 2) / Float(size)  // middle of the white 4x4 block
            reset()
        }

        func reset() {
            shelves = [(y: 0, height: 4, x: 5)]  // keep the white block
            nextY = 5
        }
    }

    let gpu: GPUContext
    let size = 1024
    let maxPages = 4
    private(set) var pages: [Page] = []
    /// Changes when the atlas is cleared, so that texture coordinates from before are no good.
    private(set) var generation = 0
    private var glyphs: [Key: Glyph] = [:]
    /// Fonts with glyphs here, kept alive so their ObjectIdentifiers stay unique.
    private var fonts: [ObjectIdentifier: Font] = [:]

    init(gpu: GPUContext) {
        self.gpu = gpu
        pages = [Page(gpu: gpu, size: size)]
    }

    /// Finds or renders a glyph. Returns nil for glyphs with no pixels (spaces).
    func glyph(_ font: Font, _ glyph: Int32, quarterPixels: Int32, subpixel: UInt8) -> Glyph? {
        let key = Key(font: ObjectIdentifier(font), glyph: glyph, quarterPixels: quarterPixels, subpixel: subpixel)
        if let found = glyphs[key] { return found.width > 0 ? found : nil }
        fonts[key.font] = font

        let bitmap = font.rasterize(glyph, pixelSize: Float(quarterPixels) / 4, shiftX: Float(subpixel) / 4)
        guard bitmap.width > 0 else {
            glyphs[key] = Glyph(page: 0, x: 0, y: 0, width: 0, height: 0, uv0: .zero, uv1: .zero)
            return nil
        }
        // A transparent border keeps neighbours out when the glyph is drawn scaled or rotated.
        let w = bitmap.width + 2, h = bitmap.height + 2
        guard w <= size, h <= size, let (pageIndex, x, y) = allocate(width: w, height: h) else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for row in 0..<bitmap.height {
            for col in 0..<bitmap.width {
                let c = bitmap.coverage[row * bitmap.width + col]
                let i = ((row + 1) * w + col + 1) * 4
                pixels[i] = c; pixels[i + 1] = c; pixels[i + 2] = c; pixels[i + 3] = c
            }
        }
        gpu.write(pixels: pixels, to: pages[pageIndex].texture, region: PixelRect(x: x, y: y, width: w, height: h))
        let s = Float(size)
        let result = Glyph(page: pageIndex, x: bitmap.x - 1, y: bitmap.y - 1, width: w, height: h,
                           uv0: Vec2(Float(x), Float(y)) / s, uv1: Vec2(Float(x + w), Float(y + h)) / s)
        glyphs[key] = result
        return result
    }

    /// Shelf packing: rows of similar height, filled left to right.
    private func allocate(width: Int, height: Int) -> (page: Int, x: Int, y: Int)? {
        for (pageIndex, page) in pages.enumerated().reversed() {
            if let spot = allocate(in: page, width: width, height: height) { return (pageIndex, spot.x, spot.y) }
            break  // only the newest page has room worth looking for
        }
        if pages.count < maxPages {
            pages.append(Page(gpu: gpu, size: size))
        } else {
            // Full: start over. Glyphs already placed in this frame may show wrongly for a frame.
            print("[Jynx2D] glyph atlas full; clearing it")
            generation += 1
            glyphs.removeAll()
            fonts.removeAll()
            pages.forEach { $0.reset() }
            pages = [pages[0]]
        }
        guard let spot = allocate(in: pages[pages.count - 1], width: width, height: height) else { return nil }
        return (pages.count - 1, spot.x, spot.y)
    }

    private func allocate(in page: Page, width: Int, height: Int) -> (x: Int, y: Int)? {
        for i in page.shelves.indices {
            let shelf = page.shelves[i]
            if height <= shelf.height, height * 4 >= shelf.height * 3, shelf.x + width <= size {
                page.shelves[i].x += width + 1
                return (shelf.x, shelf.y)
            }
        }
        // Rounded-up shelf heights let later glyphs of nearby sizes share the shelf.
        let shelfHeight = min(size, (height + 3) & ~3)
        guard page.nextY + shelfHeight <= size else { return nil }
        page.shelves.append((y: page.nextY, height: shelfHeight, x: width + 1))
        page.nextY += shelfHeight + 1
        return (0, page.shelves[page.shelves.count - 1].y)
    }
}
