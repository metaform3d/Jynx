// Shapes -> triangles, with anti-aliased edges: every outline gets a 1-pixel "fringe" that
// fades from the color to transparent (the NanoVG approach). Works in target pixels.
import JynxCore

/// How the ends of open strokes look.
public enum LineCap: Sendable {
    /// Stop at the end point.
    case butt
    /// Extend past the end point by half the line width.
    case square
}

/// Vertex for the canvas shader. `color` is premultiplied RGBA8 (r in the lowest byte) and
/// multiplies the texel; `add` is straight RGB8, added in proportion to the texel's alpha.
struct CanvasVertex: BitwiseCopyable {
    var x, y, u, v: Float
    var color: UInt32
    var add: UInt32 = 0
}

/// Triangle lists in the making. Indices count from the start of `vertices`.
struct Mesh {
    var vertices: [CanvasVertex] = []
    var indices: [UInt32] = []

    mutating func removeAll() {
        vertices.removeAll(keepingCapacity: true)
        indices.removeAll(keepingCapacity: true)
    }

    /// Adds a copy of `other`, moved by (dx, dy).
    mutating func append(_ other: Mesh, dx: Float, dy: Float) {
        let firstVertex = vertices.count, firstIndex = indices.count
        vertices.append(contentsOf: other.vertices)
        vertices.withUnsafeMutableBufferPointer { all in
            for i in firstVertex..<all.count { all[i].x += dx; all[i].y += dy }
        }
        indices.append(contentsOf: other.indices)
        indices.withUnsafeMutableBufferPointer { all in
            for i in firstIndex..<all.count { all[i] += UInt32(firstVertex) }
        }
    }

    @inline(__always) mutating func add(_ p: Vec2, _ uv: Vec2, _ color: UInt32) -> UInt32 {
        vertices.append(CanvasVertex(x: p.x, y: p.y, u: uv.x, v: uv.y, color: color))
        return UInt32(vertices.count - 1)
    }

    @inline(__always) mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        indices.append(a); indices.append(b); indices.append(c)
    }

    @inline(__always) mutating func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
        triangle(a, b, c); triangle(a, c, d)
    }

    // MARK: Fills

    /// Fills a simple polygon (convex or concave, either winding) with anti-aliased edges.
    mutating func fillPolygon(_ input: [Vec2], color: UInt32, uv: Vec2) {
        let points = cleaned(input, closed: true)
        let n = points.count
        guard n >= 3 else { return }
        var area: Float = 0
        for i in 0..<n { area += cross(points[i], points[(i + 1) % n]) }
        guard abs(area) > 1e-4 else { return }
        let orientation: Float = area > 0 ? 1 : -1

        // Outward normal of each edge i (points[i] -> points[i+1]).
        var normals: [Vec2] = []
        normals.reserveCapacity(n)
        for i in 0..<n {
            let e = points[(i + 1) % n] - points[i]
            let len = max(length(e), 1e-6)
            normals.append(Vec2(e.y, -e.x) * (orientation / len))
        }

        // Inner (opaque) and outer (transparent) ring, half a pixel either side of the edge.
        let first = UInt32(vertices.count)
        for i in 0..<n {
            let offset = miter(normals[(i + n - 1) % n], normals[i], limit: 4)
            _ = add(points[i] - offset * 0.5, uv, color)
            _ = add(points[i] + offset * 0.5, uv, 0)
        }
        let inner = { (i: Int) in first + UInt32(2 * i) }

        // Interior.
        if isConvex(points) {
            for i in 1..<(n - 1) { triangle(inner(0), inner(i), inner(i + 1)) }
        } else {
            for (a, b, c) in earClip(points, orientation: orientation) { triangle(inner(a), inner(b), inner(c)) }
        }
        // Fringe.
        for i in 0..<n {
            let j = (i + 1) % n
            quad(inner(i), inner(i) + 1, inner(j) + 1, inner(j))
        }
    }

    // MARK: Strokes

    /// Strokes a polyline `width` pixels wide, with miter joins and anti-aliased edges.
    mutating func strokePolyline(_ input: [Vec2], closed: Bool, width: Float, cap: LineCap, color: UInt32, uv: Vec2) {
        var points = cleaned(input, closed: closed)
        let closed = closed && points.count >= 3
        guard points.count >= 2, width > 0 else { return }
        // Lines thinner than a pixel are drawn a pixel wide and fainter.
        var color = color
        var width = width
        if width < 1 { color = scaled(color, by: width); width = 1 }
        let core = width / 2 - 0.5, outer = width / 2 + 0.5

        let n = points.count
        let segments = closed ? n : n - 1
        var directions: [Vec2] = []
        directions.reserveCapacity(segments)
        for i in 0..<segments {
            let e = points[(i + 1) % n] - points[i]
            directions.append(e / max(length(e), 1e-6))
        }
        if !closed && cap == .square {
            points[0] -= directions[0] * (width / 2)
            points[n - 1] += directions[segments - 1] * (width / 2)
        }
        let left = { (d: Vec2) in Vec2(d.y, -d.x) }

        // Four vertices per point, across the line: outer-left, core-left, core-right, outer-right.
        let first = UInt32(vertices.count)
        for i in 0..<n {
            var p = points[i]
            let offset: Vec2
            if closed || (i > 0 && i < n - 1) {
                offset = miter(left(directions[(i + segments - 1) % segments]), left(directions[i % segments]), limit: 4)
            } else if i == 0 {
                offset = left(directions[0])
                p += directions[0] * 0.5  // room for the end's fringe
            } else {
                offset = left(directions[segments - 1])
                p -= directions[segments - 1] * 0.5
            }
            _ = add(p + offset * outer, uv, 0)
            _ = add(p + offset * core, uv, color)
            _ = add(p - offset * core, uv, color)
            _ = add(p - offset * outer, uv, 0)
        }
        let ring = { (i: Int) in first + UInt32(4 * i) }
        for i in 0..<segments {
            let a = ring(i), b = ring((i + 1) % n)
            quad(a, a + 1, b + 1, b)
            quad(a + 1, a + 2, b + 2, b + 1)
            quad(a + 2, a + 3, b + 3, b + 2)
        }

        // Fringes across the two ends.
        if !closed {
            for (i, inward) in [(0, directions[0]), (n - 1, -directions[segments - 1])] {
                let r = ring(i)
                let p = points[i] - inward * 0.5
                let side = Vec2(inward.y, -inward.x) * (i == 0 ? 1 : -1)  // same side as ring vertex 0
                let capLeft = add(p + side * outer, uv, 0)
                let capRight = add(p - side * outer, uv, 0)
                quad(capLeft, capRight, r + 2, r + 1)
                triangle(capLeft, r + 1, r)
                triangle(capRight, r + 3, r + 2)
            }
        }
    }

    // MARK: Textured quads

    /// A quad with corners in order top-left, top-right, bottom-right, bottom-left.
    mutating func texturedQuad(_ p: (Vec2, Vec2, Vec2, Vec2), uv0: Vec2, uv1: Vec2, color: UInt32, add extra: UInt32 = 0) {
        let base = UInt32(vertices.count)
        vertices.append(CanvasVertex(x: p.0.x, y: p.0.y, u: uv0.x, v: uv0.y, color: color, add: extra))
        vertices.append(CanvasVertex(x: p.1.x, y: p.1.y, u: uv1.x, v: uv0.y, color: color, add: extra))
        vertices.append(CanvasVertex(x: p.2.x, y: p.2.y, u: uv1.x, v: uv1.y, color: color, add: extra))
        vertices.append(CanvasVertex(x: p.3.x, y: p.3.y, u: uv0.x, v: uv1.y, color: color, add: extra))
        quad(base, base + 1, base + 2, base + 3)
    }
}

// MARK: - Helpers

/// Drops repeated points (and a final point equal to the first, for closed outlines).
private func cleaned(_ points: [Vec2], closed: Bool) -> [Vec2] {
    var result: [Vec2] = []
    result.reserveCapacity(points.count)
    for p in points where result.last.map({ length(p - $0) > 1e-3 }) ?? true { result.append(p) }
    if closed, result.count > 1, length(result[0] - result[result.count - 1]) <= 1e-3 { result.removeLast() }
    return result
}

/// The offset direction at a corner between edges with unit normals n0 and n1: reaches
/// distance 1 from both edges, but at most `limit` from the corner.
private func miter(_ n0: Vec2, _ n1: Vec2, limit: Float) -> Vec2 {
    let mid = (n0 + n1) * 0.5
    let d2 = (mid * mid).sum()
    if d2 < 1e-6 { return n1 }
    return mid * min(1 / d2, limit)
}

private func isConvex(_ points: [Vec2]) -> Bool {
    let n = points.count
    var sign: Float = 0
    for i in 0..<n {
        let c = cross(points[(i + 1) % n] - points[i], points[(i + 2) % n] - points[(i + 1) % n])
        if abs(c) < 1e-6 { continue }
        if sign == 0 { sign = c } else if (c > 0) != (sign > 0) { return false }
    }
    return true
}

/// Triangulates a simple polygon by ear clipping. O(n²); fine for UI-sized outlines.
private func earClip(_ points: [Vec2], orientation: Float) -> [(Int, Int, Int)] {
    var remaining = Array(points.indices)
    var triangles: [(Int, Int, Int)] = []
    triangles.reserveCapacity(points.count - 2)
    var i = 0
    var sinceLastEar = 0
    while remaining.count > 3 {
        let m = remaining.count
        let ia = remaining[(i + m - 1) % m], ib = remaining[i % m], ic = remaining[(i + 1) % m]
        let a = points[ia], b = points[ib], c = points[ic]
        var isEar = cross(b - a, c - b) * orientation > 0
        if isEar {
            for j in remaining where j != ia && j != ib && j != ic {
                if inTriangle(points[j], a, b, c, orientation) { isEar = false; break }
            }
        }
        if isEar {
            triangles.append((ia, ib, ic))
            remaining.remove(at: i % m)
            sinceLastEar = 0
            i = i % (m - 1)
        } else {
            i = (i + 1) % m
            sinceLastEar += 1
            if sinceLastEar > m { break }  // not a simple polygon: fan the rest
        }
    }
    for k in 1..<(remaining.count - 1) { triangles.append((remaining[0], remaining[k], remaining[k + 1])) }
    return triangles
}

private func inTriangle(_ p: Vec2, _ a: Vec2, _ b: Vec2, _ c: Vec2, _ orientation: Float) -> Bool {
    cross(b - a, p - a) * orientation >= 0 && cross(c - b, p - b) * orientation >= 0 && cross(a - c, p - c) * orientation >= 0
}

/// Packs a color as premultiplied RGBA8.
func packPremultiplied(_ c: Color) -> UInt32 {
    let a = min(max(c.a, 0), 1)
    func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * a * 255).rounded()) }
    return byte(c.r) | byte(c.g) << 8 | byte(c.b) << 16 | UInt32((a * 255).rounded()) << 24
}

/// A premultiplied color made fainter.
func scaled(_ color: UInt32, by f: Float) -> UInt32 {
    var result: UInt32 = 0
    for shift in stride(from: 0, to: 32, by: 8) {
        result |= UInt32((Float((color >> UInt32(shift)) & 0xFF) * f).rounded()) << UInt32(shift)
    }
    return result
}
