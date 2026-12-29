import Jynx2D
import JynxCore
import JynxGPU
import Observation

/// One of nine points on a rectangle: (top, middle, bottom) x (left, center, right).
public enum NinePoint: Sendable, CaseIterable {
    case topLeft, topCenter, topRight
    case middleLeft, middleCenter, middleRight
    case bottomLeft, bottomCenter, bottomRight

    /// Where the point lies across the rectangle: 0 left, 0.5 center, 1 right.
    public var fractionX: Double {
        switch self {
        case .topLeft, .middleLeft, .bottomLeft: 0
        case .topCenter, .middleCenter, .bottomCenter: 0.5
        case .topRight, .middleRight, .bottomRight: 1
        }
    }

    /// Where the point lies down the rectangle: 0 top, 0.5 middle, 1 bottom.
    public var fractionY: Double {
        switch self {
        case .topLeft, .topCenter, .topRight: 0
        case .middleLeft, .middleCenter, .middleRight: 0.5
        case .bottomLeft, .bottomCenter, .bottomRight: 1
        }
    }
}

/// A layer's size in pixels, worked out from its parent's size in pixels.
/// It can read `@Observable` state: when that changes, the layer is placed again.
@MainActor
public struct LayerSize {
    public let compute: @MainActor (_ parent: Size) -> Size

    public init(_ compute: @escaping @MainActor (_ parent: Size) -> Size) {
        self.compute = compute
    }

    /// The parent's size.
    public static var fill: LayerSize { LayerSize { $0 } }

    /// A fixed size in pixels.
    public static func fixed(width: Double, height: Double) -> LayerSize {
        LayerSize { _ in Size(width: width, height: height) }
    }

    /// A share of the parent's width and height (1 = all of it).
    public static func fraction(width: Double, height: Double) -> LayerSize {
        LayerSize { Size(width: $0.width * width, height: $0.height * height) }
    }
}

/// A layer's offset in pixels (x to the right, y down), worked out from its parent's size.
@MainActor
public struct LayerOffset {
    public let compute: @MainActor (_ parent: Size) -> (x: Double, y: Double)

    public init(_ compute: @escaping @MainActor (_ parent: Size) -> (x: Double, y: Double)) {
        self.compute = compute
    }

    /// A fixed offset in pixels.
    public init(x: Double, y: Double) {
        compute = { _ in (x, y) }
    }

    public static var zero: LayerOffset { LayerOffset(x: 0, y: 0) }
}

/// Decides where a layer is and what its coordinates are, given the rect it is placed in.
///
/// `FillPlacement` is what layers get by default, and `AnchoredPlacement` puts one in a corner, at an
/// edge or in the middle. Write another for anything else:
///
///     /// A 1280 x 720 field, as big as fits, in the middle.
///     @Observable final class FieldPlacement: LayerPlacement {
///         func place(in parent: Rect) -> LayerGeometry {
///             let scale = max(1280 / parent.width, 720 / parent.height)  // units per pixel
///             return AnchoredPlacement(size: .fixed(width: 1280 / scale, height: 720 / scale),
///                                      pin: .middleCenter, scale: scale).place(in: parent)
///         }
///     }
///
/// It is `@Observable`: when something that `place` read changes, here or in other observable
/// objects, a frame is drawn with the layer in its new place. A layer can be its own placement:
/// conform to this too, and return `self` from `placement`.
@MainActor
public protocol LayerPlacement: AnyObject, Observable {
    /// Where the layer goes. `parent` is the rect of its `parentLayer`, or the app's area without
    /// one, in the app's pixels; so is the result. Called for every event and frame, so it should be quick.
    func place(in parent: Rect) -> LayerGeometry
}

/// The whole parent, with the parent's pixels as coordinates: what layers get by default.
@Observable @MainActor
public final class FillPlacement: LayerPlacement {
    public init() {}
    public func place(in parent: Rect) -> LayerGeometry { LayerGeometry(rect: parent, origin: .topLeft) }
}

/// Places a layer by putting a point of its rect on a point of its parent's.
///
/// - `size` gives its width and height, then its `anchor` point is put
///   on the parent's `pin` point, moved by `offset`. The rect is rounded to whole pixels.
/// - `origin` is the point of the rect where the layer's (0, 0) lies, and `scale` is how many
///   of the layer's units make one pixel. Local coordinates are `(pixel - origin) * scale`,
///   with y down.
///
/// A mini-map in the bottom-right corner, a fifth of the screen's average side, 20 pixels in
/// from the edges, with (0, 0) at its middle and 10 units per pixel:
///
///     AnchoredPlacement(
///         size: LayerSize { p in let side = 0.2 * (p.width + p.height) / 2; return Size(width: side, height: side) },
///         pin: .bottomRight, offset: LayerOffset(x: -20, y: -20),
///         origin: .middleCenter, scale: 10)
///
/// On a 600 x 400 screen its rect is 100 x 100 pixels at (480, 280), and its own coordinates
/// run from (-500, -500) to (500, 500).
///
/// Changing a property moves the layer. A placement can be shared by several layers.
@Observable @MainActor
public final class AnchoredPlacement: LayerPlacement {
    public var size: LayerSize
    /// The point on the parent's rect that `anchor` is put on.
    public var pin: NinePoint
    /// The point on this layer's rect that goes on `pin`.
    public var anchor: NinePoint
    /// Added after aligning `anchor` with `pin`, in pixels.
    public var offset: LayerOffset
    /// Where (0, 0) is in this layer's coordinates.
    public var origin: NinePoint
    /// Layer units per pixel. Must be positive.
    public var scale: Double

    /// `anchor` defaults to the same point as `pin`, which tucks the layer into that corner
    /// (or against that edge, or in the middle) of its parent.
    public init(size: LayerSize = .fill, pin: NinePoint = .topLeft, anchor: NinePoint? = nil,
                offset: LayerOffset = .zero, origin: NinePoint = .topLeft, scale: Double = 1) {
        self.size = size
        self.pin = pin
        self.anchor = anchor ?? pin
        self.offset = offset
        self.origin = origin
        self.scale = scale
    }

    public func place(in parent: Rect) -> LayerGeometry {
        let parentSize = Size(width: parent.width, height: parent.height)
        let size = size.compute(parentSize), offset = offset.compute(parentSize)
        let width = size.width.isFinite ? max(0, size.width) : 0
        let height = size.height.isFinite ? max(0, size.height) : 0
        return LayerGeometry(
            rect: Rect(x: parent.x + pin.fractionX * parent.width + offset.x - anchor.fractionX * width,
                       y: parent.y + pin.fractionY * parent.height + offset.y - anchor.fractionY * height,
                       width: width, height: height),
            origin: origin, scale: scale)
    }
}

/// A placed layer: its rect in the app's pixels, and how its own coordinates map onto them.
public struct LayerGeometry: Equatable, Sendable {
    /// Where the layer is, in the app's pixels (whole numbers).
    public private(set) var rect: Rect
    /// From the layer's coordinates to app pixels: apply it to a `Canvas` (with
    /// `canvas.clip` to `rect` first, if drawing must stay inside) to draw in layer units.
    public private(set) var transform: Transform2D

    /// Covers `rect`, with the app's pixels as coordinates (the app's own geometry).
    public init(rect: Rect) {
        self.rect = rect
        transform = .identity
    }

    /// Covers `rect` (app pixels, rounded to whole ones), with any coordinates: `transform` goes from the layer's
    /// to app pixels, and may turn them. The rect itself doesn't turn. A transform that
    /// can't be undone is replaced by one with (0, 0) at the rect's corner.
    public init(rect: Rect, transform: Transform2D) {
        self.rect = Self.wholePixels(rect)
        let isUsable = transform.inverted.map { [$0.a, $0.b, $0.c, $0.d, $0.tx, $0.ty].allSatisfy(\.isFinite) } ?? false
        self.transform = isUsable ? transform : .translation(x: self.rect.x, y: self.rect.y)
    }

    /// Covers `rect` (app pixels, rounded to whole ones), with (0, 0) at its `origin` point and `scale` of the
    /// layer's units to a pixel (1 if it isn't positive).
    public init(rect: Rect, origin: NinePoint, scale: Double = 1) {
        let rect = Self.wholePixels(rect), pixels = scale > 0 && scale.isFinite ? 1 / scale : 1
        self.init(rect: rect, transform: Transform2D(
            a: pixels, b: 0, c: 0, d: pixels,
            tx: rect.x + origin.fractionX * rect.width, ty: rect.y + origin.fractionY * rect.height))
    }

    /// The edges rounded, so that neighbours still touch. Anything not finite counts as 0.
    private static func wholePixels(_ rect: Rect) -> Rect {
        func finite(_ v: Double) -> Double { v.isFinite ? v : 0 }
        let x = finite(rect.x), y = finite(rect.y), x0 = x.rounded(), y0 = y.rounded()
        return Rect(x: x0, y: y0, width: (x + max(0, finite(rect.width))).rounded() - x0,
                    height: (y + max(0, finite(rect.height))).rounded() - y0)
    }

    /// The same, moved so that the rect starts at the app's top-left pixel.
    var inCorner: LayerGeometry {
        var moved = self
        moved.rect.x = 0
        moved.rect.y = 0
        moved.transform.tx -= rect.x
        moved.transform.ty -= rect.y
        return moved
    }

    /// The app pixel where the layer's (0, 0) lies.
    public var originX: Double { transform.tx }
    public var originY: Double { transform.ty }

    /// Layer units per pixel (on average, if the transform stretches one way more than the other).
    public var scale: Double {
        let t = transform
        return t.b == 0 && t.c == 0 && t.a == t.d ? 1 / abs(t.a) : 1 / abs(t.a * t.d - t.b * t.c).squareRoot()
    }

    /// The rect in the layer's own coordinates (from (-500, -500) to (500, 500) for the
    /// mini-map in `AnchoredPlacement`). If they are turned, the box around it.
    public var bounds: Rect {
        let size = vectorToLocal(x: rect.width, y: rect.height)
        if transform.b == 0, transform.c == 0, size.x >= 0, size.y >= 0 {
            let corner = toLocal(x: rect.x, y: rect.y)
            return Rect(x: corner.x, y: corner.y, width: size.x, height: size.y)
        }
        return Self.box(around: rect) { toLocal(x: $0, y: $1) }
    }

    /// The rect as a scissor rectangle, for drawing with the GPU API directly.
    public var pixelRect: PixelRect {
        PixelRect(x: Int(rect.x), y: Int(rect.y), width: Int(rect.width), height: Int(rect.height))
    }

    /// An app pixel in the layer's coordinates.
    public func toLocal(x: Double, y: Double) -> (x: Double, y: Double) {
        vectorToLocal(x: x - transform.tx, y: y - transform.ty)
    }

    /// A point in the layer's coordinates, in app pixels.
    public func toPixels(x: Double, y: Double) -> (x: Double, y: Double) {
        transform.apply(x: x, y: y)
    }

    /// A rect in the layer's coordinates, in app pixels. If they are turned, the box around it.
    public func toPixels(_ rect: Rect) -> Rect {
        Self.box(around: rect) { toPixels(x: $0, y: $1) }
    }

    /// An event in app pixels, in the layer's coordinates.
    public func toLocal(_ event: InputEvent) -> InputEvent {
        event.mapped(point: { toLocal(x: $0, y: $1) }, distance: { vectorToLocal(x: $0, y: $1) })
    }

    /// An event in the layer's coordinates, in app pixels.
    public func toPixels(_ event: InputEvent) -> InputEvent {
        let t = transform
        return event.mapped(point: { t.apply(x: $0, y: $1) }, distance: { (t.a * $0 + t.c * $1, t.b * $0 + t.d * $1) })
    }

    /// A distance in app pixels, in the layer's units.
    private func vectorToLocal(x: Double, y: Double) -> (x: Double, y: Double) {
        let t = transform
        if t.b == 0, t.c == 0 { return (x / t.a, y / t.d) }  // the usual case, and exact for whole numbers
        let det = t.a * t.d - t.b * t.c
        return ((t.d * x - t.c * y) / det, (t.a * y - t.b * x) / det)
    }

    private static func box(around rect: Rect, _ map: (Double, Double) -> (x: Double, y: Double)) -> Rect {
        let corners = [map(rect.x, rect.y), map(rect.maxX, rect.y), map(rect.maxX, rect.maxY), map(rect.x, rect.maxY)]
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let x = xs.min()!, y = ys.min()!
        return Rect(x: x, y: y, width: xs.max()! - x, height: ys.max()! - y)
    }
}
