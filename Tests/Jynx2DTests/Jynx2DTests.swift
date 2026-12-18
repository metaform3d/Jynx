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
