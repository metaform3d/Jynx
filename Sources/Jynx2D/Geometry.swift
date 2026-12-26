import JynxCore

/// A 2D affine transform: `x' = a*x + c*y + tx`, `y' = b*x + d*y + ty`.
/// Same layout as the HTML canvas's `setTransform(a, b, c, d, e, f)`.
public struct Transform2D: Equatable, Sendable {
    public var a, b, c, d, tx, ty: Double

    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }

    public static let identity = Transform2D(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

    public static func translation(x: Double, y: Double) -> Transform2D {
        Transform2D(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y)
    }

    public static func scale(x: Double, y: Double) -> Transform2D {
        Transform2D(a: x, b: 0, c: 0, d: y, tx: 0, ty: 0)
    }

    /// Clockwise on screen (y points down) for positive angles, as in the HTML canvas.
    public static func rotation(_ radians: Double) -> Transform2D {
        let s = sin(radians), c = cos(radians)
        return Transform2D(a: c, b: s, c: -s, d: c, tx: 0, ty: 0)
    }

    /// `self` applied after `other`: points go through `other` first.
    public func concatenating(_ other: Transform2D) -> Transform2D {
        Transform2D(
            a: a * other.a + c * other.b, b: b * other.a + d * other.b,
            c: a * other.c + c * other.d, d: b * other.c + d * other.d,
            tx: a * other.tx + c * other.ty + tx, ty: b * other.tx + d * other.ty + ty)
    }

    public func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        (a * x + c * y + tx, b * x + d * y + ty)
    }

    /// The transform that undoes this one, or nil if it collapses space.
    public var inverted: Transform2D? {
        let det = a * d - b * c
        guard det != 0, det.isFinite else { return nil }
        let ia = d / det, ib = -b / det, ic = -c / det, id = a / det
        return Transform2D(a: ia, b: ib, c: ic, d: id, tx: -(ia * tx + ic * ty), ty: -(ib * tx + id * ty))
    }

    /// How much lengths grow, on average (square root of the area scale).
    var lengthScale: Double { abs(a * d - b * c).squareRoot() }

    /// No rotation or skew, and no flips.
    var isAxisAligned: Bool { b == 0 && c == 0 && a > 0 && d > 0 }

    @inline(__always) func point(_ x: Double, _ y: Double) -> Vec2 {
        Vec2(Float(a * x + c * y + tx), Float(b * x + d * y + ty))
    }
}

/// A rectangle in canvas coordinates.
public struct Rect: Hashable, Sendable {
    public var x, y, width, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px < maxX && py >= y && py < maxY
    }

    /// Whether the two overlap by some area (touching edges don't count).
    public func intersects(_ other: Rect) -> Bool {
        x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
    }

    public func intersection(_ other: Rect) -> Rect {
        let x0 = max(x, other.x), y0 = max(y, other.y)
        let x1 = min(maxX, other.maxX), y1 = min(maxY, other.maxY)
        return Rect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    public func insetBy(_ amount: Double) -> Rect {
        Rect(x: x + amount, y: y + amount, width: width - 2 * amount, height: height - 2 * amount)
    }
}

/// An outline made of lines and curves, in canvas coordinates. Fill it or stroke it with
/// `Canvas.fill(_:color:)` and `Canvas.stroke(_:color:lineWidth:)`.
///
/// Fills work subpath by subpath and expect simple outlines: convex or concave is fine, but
/// self-intersections and holes are not supported yet.
public struct Path: Sendable {
    enum Element: Sendable {
        case move(Double, Double)
        case line(Double, Double)
        case quad(Double, Double, Double, Double)
        case cubic(Double, Double, Double, Double, Double, Double)
        case close
    }

    var elements: [Element] = []
    private var current: (x: Double, y: Double) = (0, 0)
    private var start: (x: Double, y: Double) = (0, 0)

    public init() {}

    public init(_ build: (inout Path) -> Void) {
        build(&self)
    }

    public var isEmpty: Bool { elements.isEmpty }

    public mutating func move(to x: Double, _ y: Double) {
        elements.append(.move(x, y)); current = (x, y); start = (x, y)
    }

    public mutating func line(to x: Double, _ y: Double) {
        if elements.isEmpty { move(to: x, y); return }
        elements.append(.line(x, y)); current = (x, y)
    }

    public mutating func quad(to x: Double, _ y: Double, control cx: Double, _ cy: Double) {
        if elements.isEmpty { move(to: cx, cy) }
        elements.append(.quad(cx, cy, x, y)); current = (x, y)
    }

    public mutating func cubic(to x: Double, _ y: Double, control1 c1x: Double, _ c1y: Double, control2 c2x: Double, _ c2y: Double) {
        if elements.isEmpty { move(to: c1x, c1y) }
        elements.append(.cubic(c1x, c1y, c2x, c2y, x, y)); current = (x, y)
    }

    public mutating func close() {
        elements.append(.close); current = start
    }

    /// A circular arc around (cx, cy), from angle `start` to `end` in radians (0 points
    /// right, positive angles turn clockwise on screen). Joins the current point with a line.
    public mutating func arc(centerX cx: Double, centerY cy: Double, radius r: Double,
                             start a0: Double, end a1: Double, clockwise: Bool = true) {
        var sweep = a1 - a0
        let full = 2 * Double.pi
        if clockwise { while sweep < 0 { sweep += full } } else { while sweep > 0 { sweep -= full } }
        sweep = max(-full, min(full, sweep))
        let x0 = cx + r * cos(a0), y0 = cy + r * sin(a0)
        if elements.isEmpty { move(to: x0, y0) } else { line(to: x0, y0) }
        // Cubic Béziers of at most 90 degrees each.
        let pieces = max(1, Int((abs(sweep) / (Double.pi / 2)).rounded(.up)))
        let step = sweep / Double(pieces)
        let k = 4.0 / 3.0 * tan(step / 4)
        var angle = a0
        for _ in 0..<pieces {
            let next = angle + step
            let (s0, c0, s1, c1) = (sin(angle), cos(angle), sin(next), cos(next))
            cubic(to: cx + r * c1, cy + r * s1,
                  control1: cx + r * (c0 - k * s0), cy + r * (s0 + k * c0),
                  control2: cx + r * (c1 + k * s1), cy + r * (s1 - k * c1))
            angle = next
        }
    }

    public mutating func addRect(_ r: Rect) {
        move(to: r.x, r.y); line(to: r.maxX, r.y); line(to: r.maxX, r.maxY); line(to: r.x, r.maxY); close()
    }

    public mutating func addRoundedRect(_ r: Rect, radius: Double) {
        let radius = max(0, min(radius, r.width / 2, r.height / 2))
        guard radius > 0 else { addRect(r); return }
        let k = radius * 0.5522847498  // control point distance for a quarter circle
        move(to: r.x + radius, r.y)
        line(to: r.maxX - radius, r.y)
        cubic(to: r.maxX, r.y + radius, control1: r.maxX - radius + k, r.y, control2: r.maxX, r.y + radius - k)
        line(to: r.maxX, r.maxY - radius)
        cubic(to: r.maxX - radius, r.maxY, control1: r.maxX, r.maxY - radius + k, control2: r.maxX - radius + k, r.maxY)
        line(to: r.x + radius, r.maxY)
        cubic(to: r.x, r.maxY - radius, control1: r.x + radius - k, r.maxY, control2: r.x, r.maxY - radius + k)
        line(to: r.x, r.y + radius)
        cubic(to: r.x + radius, r.y, control1: r.x, r.y + radius - k, control2: r.x + radius - k, r.y)
        close()
    }

    public mutating func addEllipse(centerX cx: Double, centerY cy: Double, radiusX rx: Double, radiusY ry: Double) {
        let kx = rx * 0.5522847498, ky = ry * 0.5522847498
        move(to: cx + rx, cy)
        cubic(to: cx, cy + ry, control1: cx + rx, cy + ky, control2: cx + kx, cy + ry)
        cubic(to: cx - rx, cy, control1: cx - kx, cy + ry, control2: cx - rx, cy + ky)
        cubic(to: cx, cy - ry, control1: cx - rx, cy - ky, control2: cx - kx, cy - ry)
        cubic(to: cx + rx, cy, control1: cx + kx, cy - ry, control2: cx + rx, cy - ky)
        close()
    }

    public mutating func addCircle(centerX cx: Double, centerY cy: Double, radius r: Double) {
        addEllipse(centerX: cx, centerY: cy, radiusX: r, radiusY: r)
    }

    /// Turns curves into line segments in target pixels, accurate to `tolerance` pixels.
    func flatten(_ t: Transform2D, tolerance: Float = 0.2) -> [(points: [Vec2], closed: Bool)] {
        var result: [(points: [Vec2], closed: Bool)] = []
        var points: [Vec2] = []
        var last = Vec2.zero
        var subpathStart = Vec2.zero
        func finish(closed: Bool) {
            if points.count > 1 || (points.count == 1 && closed) { result.append((points, closed)) }
            points = []
        }
        for element in elements {
            switch element {
            case let .move(x, y):
                finish(closed: false)
                last = t.point(x, y); points = [last]; subpathStart = last
            case let .line(x, y):
                if points.isEmpty { points = [last] }  // after close(): continue from the start point
                last = t.point(x, y); points.append(last)
            case let .quad(cx, cy, x, y):
                if points.isEmpty { points = [last] }
                let p1 = t.point(cx, cy), p2 = t.point(x, y)
                let dd = length(last - 2 * p1 + p2)
                let n = max(1, min(100, Int((0.25 * dd / tolerance).squareRoot().rounded(.up))))
                for i in 1...n {
                    let s = Float(i) / Float(n), r = 1 - s
                    points.append(r * r * last + 2 * r * s * p1 + s * s * p2)
                }
                last = p2
            case let .cubic(c1x, c1y, c2x, c2y, x, y):
                if points.isEmpty { points = [last] }
                let p1 = t.point(c1x, c1y), p2 = t.point(c2x, c2y), p3 = t.point(x, y)
                let dd = max(length(last - 2 * p1 + p2), length(p1 - 2 * p2 + p3))
                let n = max(1, min(100, Int((0.75 * dd / tolerance).squareRoot().rounded(.up))))
                for i in 1...n {
                    let s = Float(i) / Float(n), r = 1 - s
                    points.append(r * r * r * last + 3 * r * r * s * p1 + 3 * r * s * s * p2 + s * s * s * p3)
                }
                last = p3
            case .close:
                finish(closed: true)
                last = subpathStart
            }
        }
        finish(closed: false)
        return result
    }
}

/// A width and height in points.
public struct Size: Hashable, Sendable {
    public var width, height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
    public static let zero = Size(width: 0, height: 0)

    public static func + (lhs: Size, rhs: Size) -> Size {
        .init(width: lhs.width + rhs.width, height: lhs.height + rhs.height)
    }

    public static func - (lhs: Size, rhs: Size) -> Size {
        .init(width: lhs.width - rhs.width, height: lhs.height - rhs.height)
    }
}

extension Rect {
    public var size: Size { .init(width: width, height: height) }

    public static let zero = Rect(x: 0, y: 0, width: 0, height: 0)
}
