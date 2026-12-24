import Jynx2D
import JynxCore
import JynxGPU
import JynxUI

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

/// Where a layer sits and what its coordinates are.
///
/// - The layer's rect is placed in its parent's rect (the parent layer's, or the app's area
///   when `parent` is nil): `size` gives its width and height, then its `anchor` point is put
///   on the parent's `pin` point, moved by `offset`. The rect is rounded to whole pixels.
/// - `origin` is the point of the rect where the layer's (0, 0) lies, and `scale` is how many
///   of the layer's units make one pixel. Local coordinates are `(pixel - origin) * scale`,
///   with y down.
///
/// A mini-map in the bottom-right corner, a fifth of the screen's average side, 20 pixels in
/// from the edges, with (0, 0) at its middle and 10 units per pixel:
///
///     LayerPlacement(
///         size: LayerSize { p in let side = 0.2 * (p.width + p.height) / 2; return Size(width: side, height: side) },
///         pin: .bottomRight, offset: LayerOffset(x: -20, y: -20),
///         origin: .middleCenter, scale: 10)
///
/// On a 600 x 400 screen its rect is 100 x 100 pixels at (480, 280), and its own coordinates
/// run from (-500, -500) to (500, 500).
@MainActor
public struct LayerPlacement {
    /// The layer whose rect this one is placed in; nil (or a layer not in the same app) for
    /// the app's whole area. Only its rect counts: its origin and scale don't affect this layer.
    public weak var parent: (any Layer)?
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
    public init(parent: (any Layer)? = nil, size: LayerSize = .fill, pin: NinePoint = .topLeft,
                anchor: NinePoint? = nil, offset: LayerOffset = .zero, origin: NinePoint = .topLeft,
                scale: Double = 1) {
        self.parent = parent
        self.size = size
        self.pin = pin
        self.anchor = anchor ?? pin
        self.offset = offset
        self.origin = origin
        self.scale = scale
    }

    /// The whole parent, with the parent's pixels as coordinates: what layers get by default.
    public static var fill: LayerPlacement { LayerPlacement() }
}

/// A placed layer: its rect in the app's pixels, and how its own coordinates map onto them.
public struct LayerGeometry: Equatable, Sendable {
    /// Where the layer is, in the app's pixels (whole numbers).
    public var rect: Rect
    /// The app pixel where the layer's (0, 0) lies.
    public var originX: Double
    public var originY: Double
    /// Layer units per pixel.
    public var scale: Double

    /// Covers `rect`, with the app's pixels as coordinates (the app's own geometry).
    public init(rect: Rect) {
        self.rect = rect
        originX = 0
        originY = 0
        scale = 1
    }

    /// Places a layer in `parent` (app pixels), as described on `LayerPlacement`.
    @MainActor
    public init(placement: LayerPlacement, in parent: Rect) {
        let parentSize = Size(width: parent.width, height: parent.height)
        let size = placement.size.compute(parentSize)
        let width = size.width.isFinite ? max(0, size.width) : 0
        let height = size.height.isFinite ? max(0, size.height) : 0
        let offset = placement.offset.compute(parentSize)
        let x = parent.x + placement.pin.fractionX * parent.width + offset.x - placement.anchor.fractionX * width
        let y = parent.y + placement.pin.fractionY * parent.height + offset.y - placement.anchor.fractionY * height
        let x0 = x.rounded(), y0 = y.rounded()
        rect = Rect(x: x0, y: y0, width: (x + width).rounded() - x0, height: (y + height).rounded() - y0)
        originX = rect.x + placement.origin.fractionX * rect.width
        originY = rect.y + placement.origin.fractionY * rect.height
        scale = placement.scale > 0 && placement.scale.isFinite ? placement.scale : 1
    }

    /// The same, moved so that the rect starts at the app's top-left pixel.
    var inCorner: LayerGeometry {
        var moved = self
        moved.rect.x = 0
        moved.rect.y = 0
        moved.originX -= rect.x
        moved.originY -= rect.y
        return moved
    }

    /// The rect in the layer's own coordinates (from (-500, -500) to (500, 500) for the mini-map).
    public var bounds: Rect {
        Rect(x: (rect.x - originX) * scale, y: (rect.y - originY) * scale,
             width: rect.width * scale, height: rect.height * scale)
    }

    /// The rect as a scissor rectangle, for drawing with the GPU API directly.
    public var pixelRect: PixelRect {
        PixelRect(x: Int(rect.x), y: Int(rect.y), width: Int(rect.width), height: Int(rect.height))
    }

    /// From the layer's coordinates to app pixels: apply it to a `Canvas` (with
    /// `canvas.clip` to `rect` first, if drawing must stay inside) to draw in layer units.
    public var transform: Transform2D {
        Transform2D.translation(x: originX, y: originY).concatenating(.scale(x: 1 / scale, y: 1 / scale))
    }

    /// An app pixel in the layer's coordinates.
    public func toLocal(x: Double, y: Double) -> (x: Double, y: Double) {
        ((x - originX) * scale, (y - originY) * scale)
    }

    /// A point in the layer's coordinates, in app pixels.
    public func toPixels(x: Double, y: Double) -> (x: Double, y: Double) {
        (x / scale + originX, y / scale + originY)
    }

    /// An event in app pixels, in the layer's coordinates.
    public func toLocal(_ event: InputEvent) -> InputEvent {
        event.converted(originX: originX, originY: originY, scale: scale)
    }

    /// An event in the layer's coordinates, in app pixels.
    public func toPixels(_ event: InputEvent) -> InputEvent {
        event.converted(originX: -originX * scale, originY: -originY * scale, scale: 1 / scale)
    }
}
