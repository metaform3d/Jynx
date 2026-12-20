import Jynx2D
import JynxCore
import JynxGPU

// MARK: - Shape

/// A drawn shape that fills its frame: see `Rectangle`, `RoundedRectangle`, `Capsule`,
/// `Circle` and `Ellipse`.
///
/// A shape has no size of its own. Give it one with `.frame(width:height:)` or `.flex()`, or
/// put it behind other content: children are laid over it, so they size it, as with
/// `Circle { Label("3") }.fill(.red).padding(4)`.
///
/// Set its colours with `.fill(_:)` and `.stroke(_:width:)`. Each takes a colour, a theme
/// colour (`.fill(\.accent)`) or a closure (`.fill { theme in ... }`), which is read again
/// before each layout. A shape with neither is filled with the theme's text colour. The
/// stroke is drawn inside the frame, as `border` is.
///
/// Subclasses override `path(in:inset:)`.
@MainActor
open class Shape: Node {
    private var fillSource: (@MainActor (Theme) -> Color)?
    private var strokeSource: (@MainActor (Theme) -> Color)?
    /// The fill colour as of the last layout.
    public private(set) var fillColor: Color?
    /// The stroke colour as of the last layout.
    public private(set) var strokeColor: Color?
    public var lineWidth = 1.0 { didSet { setNeedsDisplay() } }

    public override init() { super.init() }

    public override init(@NodeBuilder _ content: () -> [Node]) { super.init(content) }

    /// The shape's outline, fitted to `rect`. `inset` is how far `rect` has been moved in
    /// from the frame (half the line width, when stroking), for shapes whose corners follow
    /// the frame's.
    open func path(in rect: Rect, inset: Double) -> Path {
        Path { $0.addRect(rect) }
    }

    override open func prepare() {
        if fillSource == nil && strokeSource == nil {
            fillColor = theme.text
            strokeColor = nil
        } else {
            fillColor = fillSource?(theme)
            strokeColor = strokeSource?(theme)
        }
    }

    override var drawsOpaqueContent: Bool { true }

    override open func draw(in canvas: Canvas) {
        let dim = isEffectivelyEnabled ? 1 : 0.45
        if let fillColor, fillColor.a > 0 {
            canvas.fill(path(in: frame, inset: 0), color: fillColor.opacity(dim))
        }
        if let strokeColor, strokeColor.a > 0, lineWidth > 0 {
            let inset = lineWidth / 2
            canvas.stroke(path(in: frame.insetBy(inset), inset: inset), color: strokeColor.opacity(dim), lineWidth: lineWidth)
        }
    }
}

extension Shape {
    private func constant(_ color: Color?) -> (@MainActor (Theme) -> Color)? {
        guard let color else { return nil }
        return { _ in color }
    }

    /// Fills the shape; nil for no fill.
    @discardableResult public func fill(_ color: Color?) -> Self {
        fillSource = constant(color); setNeedsLayout(); return self
    }
    /// Fills with a theme colour, e.g. `.fill(\.accent)`: it follows theme changes.
    @discardableResult public func fill(_ color: KeyPath<Theme, Color>) -> Self {
        fillSource = { $0[keyPath: color] }; setNeedsLayout(); return self
    }
    /// Fills with a colour re-read before each layout, e.g. `.fill { theme in on ? theme.accent : theme.control }`.
    @discardableResult public func fill(_ color: @escaping @MainActor (Theme) -> Color) -> Self {
        fillSource = color; setNeedsLayout(); return self
    }

    /// Outlines the shape, inside its frame; nil for no outline.
    @discardableResult public func stroke(_ color: Color?, width: Double = 1) -> Self {
        strokeSource = constant(color); lineWidth = width; setNeedsLayout(); return self
    }
    @discardableResult public func stroke(_ color: KeyPath<Theme, Color>, width: Double = 1) -> Self {
        strokeSource = { $0[keyPath: color] }; lineWidth = width; setNeedsLayout(); return self
    }
    @discardableResult public func stroke(_ color: @escaping @MainActor (Theme) -> Color, width: Double = 1) -> Self {
        strokeSource = color; lineWidth = width; setNeedsLayout(); return self
    }
}

/// A rectangle filling the frame.
@MainActor
public final class Rectangle: Shape {
    public override init() { super.init() }
    // Restated: an inherited init loses its result builder.
    public override init(@NodeBuilder _ content: () -> [Node]) { super.init(content) }
}

/// A rectangle with rounded corners. The radius is limited to half the shorter side.
@MainActor
public final class RoundedRectangle: Shape {
    public var radius: Double { didSet { setNeedsDisplay() } }

    public init(cornerRadius: Double) {
        radius = cornerRadius
        super.init()
    }

    public init(cornerRadius: Double, @NodeBuilder _ content: () -> [Node]) {
        radius = cornerRadius
        super.init(content)
    }

    override public func path(in rect: Rect, inset: Double) -> Path {
        Path { $0.addRoundedRect(rect, radius: max(0, radius - inset)) }
    }
}

/// A rectangle with fully rounded ends (a pill): its shorter sides are semicircles.
@MainActor
public final class Capsule: Shape {
    public override init() { super.init() }
    // Restated: an inherited init loses its result builder.
    public override init(@NodeBuilder _ content: () -> [Node]) { super.init(content) }

    override public func path(in rect: Rect, inset: Double) -> Path {
        Path { $0.addRoundedRect(rect, radius: .infinity) }
    }
}

/// The largest circle that fits the frame, centred. Measured around children, it is at least
/// as wide as it is tall and the other way round, so `Circle { Label("3") }` is round.
@MainActor
public final class Circle: Shape {
    public override init() { super.init() }
    // Restated: an inherited init loses its result builder.
    public override init(@NodeBuilder _ content: () -> [Node]) { super.init(content) }

    override public func measureContent(_ available: Size) -> Size {
        let s = super.measureContent(available)
        let side = max(s.width, s.height)
        return Size(width: side, height: side)
    }

    override public func path(in rect: Rect, inset: Double) -> Path {
        Path { $0.addCircle(centerX: rect.x + rect.width / 2, centerY: rect.y + rect.height / 2,
                            radius: max(0, min(rect.width, rect.height) / 2)) }
    }
}

/// An ellipse filling the frame.
@MainActor
public final class Ellipse: Shape {
    public override init() { super.init() }
    // Restated: an inherited init loses its result builder.
    public override init(@NodeBuilder _ content: () -> [Node]) { super.init(content) }

    override public func path(in rect: Rect, inset: Double) -> Path {
        Path { $0.addEllipse(centerX: rect.x + rect.width / 2, centerY: rect.y + rect.height / 2,
                             radiusX: max(0, rect.width / 2), radiusY: max(0, rect.height / 2)) }
    }
}

// MARK: - ImageView

/// How an `ImageView` fits its image into its frame.
public enum ContentMode: Sendable {
    /// As large as fits, keeping its shape; the rest of the frame stays empty.
    case fit
    /// Covers the whole frame, keeping its shape; the parts that don't fit are cut off.
    case fill
    /// Stretched to the frame, changing its shape if need be.
    case stretch
}

/// A texture (for example from `Assets.image`), or part of one, drawn in the frame.
///
/// Its natural size is the image's size in pixels divided by `pixelsPerPoint`, scaled down
/// to fit the space it's given, keeping its shape. Set a size with `.frame` to draw it larger
/// or smaller; `contentMode` decides how it fills that frame.
///
/// For an image that loads later, bind it: `ImageView { model.logo }`. The closure is re-read
/// before each layout, so the view takes no space until the texture arrives, then lays out
/// again.
@MainActor
open class ImageView: Node {
    private let textureSource: @MainActor () -> GPUTexture?
    /// The texture as of the last layout.
    public private(set) var texture: GPUTexture?
    /// The pixel rectangle of the texture to draw (nil: all of it).
    public var source: PixelRect? { didSet { setNeedsLayout() } }
    public var contentMode = ContentMode.fit { didSet { setNeedsDisplay() } }
    /// How many of the image's pixels make one point of its natural size: 2 for an image
    /// drawn at double resolution.
    public var pixelsPerPoint = 1.0 { didSet { setNeedsLayout() } }
    /// Multiplies the image's colours: `.white` leaves it unchanged, `.white.opacity(0.5)`
    /// makes it half transparent.
    public var tint = Color.white { didSet { setNeedsDisplay() } }
    public var filter = TextureFilter.linear { didSet { setNeedsDisplay() } }

    public init(_ texture: GPUTexture?, source: PixelRect? = nil) {
        textureSource = { texture }
        self.source = source
        super.init()
    }

    public init(source: PixelRect? = nil, _ texture: @escaping @MainActor () -> GPUTexture?) {
        textureSource = texture
        self.source = source
        super.init()
    }

    override open func prepare() {
        texture = textureSource()
    }

    /// The pixel rectangle drawn, as of the last layout.
    var sourceRect: PixelRect? {
        guard let texture else { return nil }
        return source ?? PixelRect(x: 0, y: 0, width: texture.width, height: texture.height)
    }

    override open func measureContent(_ available: Size) -> Size {
        guard let src = sourceRect, src.width > 0, src.height > 0, pixelsPerPoint > 0 else { return .zero }
        return Self.naturalSize(Size(width: Double(src.width) / pixelsPerPoint, height: Double(src.height) / pixelsPerPoint),
                                fitting: available)
    }

    override var drawsOpaqueContent: Bool { texture != nil }

    override open func draw(in canvas: Canvas) {
        guard let texture, let src = sourceRect, src.width > 0, src.height > 0 else { return }
        let (dest, crop) = Self.placement(of: src, in: frame.inset(by: padding), mode: contentMode)
        guard dest.width > 0, dest.height > 0 else { return }
        let tint = isEffectivelyEnabled ? tint : tint.opacity(0.45)
        canvas.drawImage(texture, x: dest.x, y: dest.y, width: dest.width, height: dest.height,
                         source: crop, tint: tint, filter: filter)
    }

    /// `size`, scaled down (keeping its shape) if it is larger than `available`.
    static func naturalSize(_ size: Size, fitting available: Size) -> Size {
        let scale = min(1, available.width / size.width, available.height / size.height)
        return Size(width: size.width * scale, height: size.height * scale)
    }

    /// Where an image's `src` pixels go in `bounds`, and which of them are drawn.
    static func placement(of src: PixelRect, in bounds: Rect, mode: ContentMode) -> (dest: Rect, source: PixelRect) {
        let w = Double(src.width), h = Double(src.height)
        switch mode {
        case .stretch:
            return (bounds, src)
        case .fit:
            let scale = min(bounds.width / w, bounds.height / h)
            let dw = w * scale, dh = h * scale
            return (Rect(x: bounds.x + (bounds.width - dw) / 2, y: bounds.y + (bounds.height - dh) / 2,
                         width: dw, height: dh), src)
        case .fill:
            // Draw into the whole frame, from the centred part of the image with the frame's shape.
            guard bounds.width > 0, bounds.height > 0 else { return (bounds, src) }
            let scale = max(bounds.width / w, bounds.height / h)
            let cw = min(src.width, max(1, Int((bounds.width / scale).rounded())))
            let ch = min(src.height, max(1, Int((bounds.height / scale).rounded())))
            return (bounds, PixelRect(x: src.x + (src.width - cw) / 2, y: src.y + (src.height - ch) / 2, width: cw, height: ch))
        }
    }
}

extension ImageView {
    @discardableResult public func contentMode(_ mode: ContentMode) -> Self { contentMode = mode; return self }
    @discardableResult public func tint(_ color: Color) -> Self { tint = color; return self }
    /// `.nearest` keeps pixel art crisp when it's scaled up.
    @discardableResult public func filter(_ filter: TextureFilter) -> Self { self.filter = filter; return self }
    @discardableResult public func pixelsPerPoint(_ value: Double) -> Self { pixelsPerPoint = value; return self }
}
