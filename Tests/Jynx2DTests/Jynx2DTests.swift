import Testing
@testable import Jynx2D
import JynxCore

@Suite struct GeometryTests {
    @Test func transformsCompose() {
        let t = Transform2D.translation(x: 10, y: 20).concatenating(.scale(x: 2, y: 3))
        let p = t.apply(x: 1, y: 1)
        #expect(p.x == 12 && p.y == 23)  // scaled first, then moved
        let back = t.inverted!.apply(x: p.x, y: p.y)
        #expect(abs(back.x - 1) < 1e-12 && abs(back.y - 1) < 1e-12)
    }

    @Test func rotationIsClockwiseOnScreen() {
        let p = Transform2D.rotation(Double.pi / 2).apply(x: 1, y: 0)
        #expect(abs(p.x) < 1e-12 && abs(p.y - 1) < 1e-12)  // +x turns to +y (down)
    }

    @Test func circleFlattensWithinTolerance() {
        let path = Path { $0.addCircle(centerX: 0, centerY: 0, radius: 100) }
        let subpaths = path.flatten(.identity)
        #expect(subpaths.count == 1 && subpaths[0].closed)
        for p in subpaths[0].points { #expect(abs(length(p) - 100) < 0.3) }
    }

    @Test func lineAfterCloseStartsAtSubpathStart() {
        var path = Path()
        path.move(to: 0, 0); path.line(to: 10, 0); path.line(to: 10, 10); path.close()
        path.line(to: 0, 10)
        let subpaths = path.flatten(.identity)
        #expect(subpaths.count == 2)
        #expect(subpaths[1].points == [Vec2(0, 0), Vec2(0, 10)])
    }
}

@Suite struct TessellationTests {
    /// Area covered by the opaque triangles (those whose vertices all have full alpha).
    func opaqueArea(_ mesh: Mesh) -> Float {
        var area: Float = 0
        for t in stride(from: 0, to: mesh.indices.count, by: 3) {
            let v = (0..<3).map { mesh.vertices[Int(mesh.indices[t + $0])] }
            guard v.allSatisfy({ $0.color >> 24 == 255 }) else { continue }
            area += abs(cross(Vec2(v[1].x - v[0].x, v[1].y - v[0].y), Vec2(v[2].x - v[0].x, v[2].y - v[0].y))) / 2
        }
        return area
    }

    @Test func rectFillIsInsetHalfAPixel() {
        var mesh = Mesh()
        mesh.fillPolygon([Vec2(0, 0), Vec2(10, 0), Vec2(10, 10), Vec2(0, 10)], color: 0xFFFF_FFFF, uv: .zero)
        #expect(abs(opaqueArea(mesh) - 81) < 1e-3)  // 9 x 9 inside the fringe
    }

    @Test func windingDoesNotMatter() {
        var a = Mesh(), b = Mesh()
        let square = [Vec2(0, 0), Vec2(10, 0), Vec2(10, 10), Vec2(0, 10)]
        a.fillPolygon(square, color: 0xFFFF_FFFF, uv: .zero)
        b.fillPolygon(square.reversed(), color: 0xFFFF_FFFF, uv: .zero)
        #expect(abs(opaqueArea(a) - opaqueArea(b)) < 1e-3)
    }

    @Test func concavePolygonIsTriangulated() {
        // An L shape: area 300, perimeter 80, so the opaque part is about 300 - 80 * 0.5.
        var mesh = Mesh()
        mesh.fillPolygon([Vec2(0, 0), Vec2(20, 0), Vec2(20, 10), Vec2(10, 10), Vec2(10, 20), Vec2(0, 20)], color: 0xFFFF_FFFF, uv: .zero)
        #expect(abs(opaqueArea(mesh) - 261) < 1.5)
    }

    @Test func strokeCoreMatchesWidth() {
        var mesh = Mesh()
        mesh.strokePolyline([Vec2(0, 0), Vec2(100, 0)], closed: false, width: 4, cap: .butt, color: 0xFFFF_FFFF, uv: .zero)
        // Core is width - 1 pixels wide, and 1 pixel shorter (half a pixel at each end).
        #expect(abs(opaqueArea(mesh) - 3 * 99) < 1e-2)
    }

    @Test func colorsArePremultiplied() {
        #expect(packPremultiplied(Color(r: 1, g: 0.5, b: 0, a: 0.5)) == 0x80_00_40_80)
    }
}

@Suite struct FontTests {
    @Test func defaultFontMeasures() {
        let font = Font.default
        let m = font.metrics(size: 20)
        #expect(m.ascent > 15 && m.ascent < 25)
        #expect(m.descent > 3 && m.descent < 8)
        let w = font.width(of: "Hello", size: 20)
        #expect(w > 40 && w < 60)
        #expect(font.width(of: "ab\nabcd", size: 20) == font.width(of: "abcd", size: 20))
    }

    @Test func kerningIsApplied() {
        let font = Font.default
        let av = font.width(of: "AV", size: 100)
        let separate = font.width(of: "A", size: 100) + font.width(of: "V", size: 100)
        #expect(av < separate)
    }

    @Test func glyphsRasterize() {
        let font = Font.default
        let bitmap = font.rasterize(font.glyph(for: "H"), pixelSize: 32, shiftX: 0)
        #expect(bitmap.width > 10 && bitmap.height > 15)
        #expect(bitmap.y < 0)  // above the baseline
        #expect(bitmap.coverage.contains(255))
    }

    @Test func badDataIsRejected() {
        #expect(Font(data: [1, 2, 3, 4]) == nil)
    }
}

@Suite struct SpriteColorTests {
    /// What the canvas shader does with a sprite's vertex colours: `t * multiply + add * t.a`,
    /// on a premultiplied texel t. Returns premultiplied RGBA.
    func shade(_ info: SpriteInfo, texel t: (r: Double, g: Double, b: Double, a: Double)) -> [Double] {
        let (m, add) = info.packedColors
        func c(_ v: UInt32, _ i: Int) -> Double { Double((v >> (8 * UInt32(i))) & 0xFF) / 255 }
        return [t.r * c(m, 0) + c(add, 0) * t.a, t.g * c(m, 1) + c(add, 1) * t.a,
                t.b * c(m, 2) + c(add, 2) * t.a, t.a * c(m, 3)]
    }

    /// The formula, in straight alpha, then premultiplied for comparison.
    func expected(rgb: [Double], a: Double, tint: [Double], fade: Double, dissolve: Double) -> [Double] {
        let alpha = a * (1 - dissolve)
        return rgb.indices.map { (rgb[$0] * (1 - fade) + tint[$0]) * alpha } + [alpha]
    }

    func close(_ x: [Double], _ y: [Double]) -> Bool {
        zip(x, y).allSatisfy { abs($0 - $1) < 1.5 / 255 }
    }

    @Test func defaultsLeaveTheImageAlone() {
        #expect(close(shade(SpriteInfo(x: 0, y: 0), texel: (0.3, 0.2, 0.1, 0.5)), [0.3, 0.2, 0.1, 0.5]))
    }

    @Test func matchesTheFormula() {
        let rgb = [0.8, 0.4, 0.2], a = 0.6, tint = [0.1, 0.3, 0.0]
        let info = SpriteInfo(x: 0, y: 0, tint: Color(r: tint[0], g: tint[1], b: tint[2]), fade: 0.25, dissolve: 0.5)
        let texel = (rgb[0] * a, rgb[1] * a, rgb[2] * a, a)  // premultiplied
        #expect(close(shade(info, texel: texel), expected(rgb: rgb, a: a, tint: tint, fade: 0.25, dissolve: 0.5)))
    }

    @Test func fullFadeWithWhiteTintIsASilhouette() {
        let info = SpriteInfo(x: 0, y: 0, tint: .white, fade: 1)
        #expect(close(shade(info, texel: (0.1, 0.2, 0.05, 0.5)), [0.5, 0.5, 0.5, 0.5]))  // white at the image's alpha
        #expect(close(shade(info, texel: (0, 0, 0, 0)), [0, 0, 0, 0]))  // transparent pixels stay so
    }

    @Test func fullDissolveIsInvisible() {
        let info = SpriteInfo(x: 0, y: 0, tint: .white, dissolve: 1)
        #expect(close(shade(info, texel: (0.5, 0.5, 0.5, 1)), [0, 0, 0, 0]))
    }
}

@Suite struct SpriteHitTests {
    /// Two 4 x 4 cells side by side. Cell 0: opaque except a clear top-left pixel and a
    /// half-transparent top-right one. Cell 1: all clear except its bottom-right pixel.
    let mask: AlphaMask = {
        var values = [UInt8](repeating: 0, count: 8 * 4)
        for y in 0..<4 { for x in 0..<4 { values[y * 8 + x] = 255 } }
        values[0] = 0
        values[3] = 128
        values[3 * 8 + 7] = 255
        return AlphaMask(width: 8, height: 4, values: values)
    }()
    let cell0 = Rect(x: 0, y: 0, width: 4, height: 4)
    let cell1 = Rect(x: 4, y: 0, width: 4, height: 4)

    @Test func transparentPixelsDontCount() {
        #expect(Sprite.covers(local: (1.5, 1.5), source: cell0, mask: mask, alphaCutoff: 0.5))
        #expect(!Sprite.covers(local: (0.5, 0.5), source: cell0, mask: mask, alphaCutoff: 0.5))
    }

    @Test func cutoffDecidesForHalfTransparentPixels() {
        #expect(Sprite.covers(local: (3.5, 0.5), source: cell0, mask: mask, alphaCutoff: 0.5))   // 128/255 ≥ 0.5
        #expect(!Sprite.covers(local: (3.5, 0.5), source: cell0, mask: mask, alphaCutoff: 0.6))
        #expect(Sprite.covers(local: (0.5, 0.5), source: cell0, mask: mask, alphaCutoff: 0))      // 0: the whole rect
    }

    @Test func readsTheDrawnImagesCell() {
        #expect(Sprite.covers(local: (3.5, 3.5), source: cell1, mask: mask, alphaCutoff: 0.5))
        #expect(!Sprite.covers(local: (1.5, 1.5), source: cell1, mask: mask, alphaCutoff: 0.5))
    }

    @Test func withoutAMaskTheRectCounts() {
        #expect(Sprite.covers(local: (0.5, 0.5), source: cell0, mask: nil, alphaCutoff: 0.5))
        #expect(!Sprite.covers(local: (4.5, 0.5), source: cell0, mask: nil, alphaCutoff: 0.5))  // outside the rect
    }

    @Test func maskFromImageKeepsAlpha() {
        let image = Image(width: 2, height: 1, rgba: [255, 0, 0, 10, 0, 255, 0, 200])
        #expect(AlphaMask(image).values == [10, 200])
    }
}
