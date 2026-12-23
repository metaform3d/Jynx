import Jynx2D
import JynxCore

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

/// Space around a node's content, in points.
public struct EdgeInsets: Hashable, Sendable {
    public var top, left, bottom, right: Double

    public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
        self.top = top; self.left = left; self.bottom = bottom; self.right = right
    }
    public init(all: Double) { self.init(top: all, left: all, bottom: all, right: all) }
    public init(horizontal: Double = 0, vertical: Double = 0) {
        self.init(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    public static let zero = EdgeInsets()
    public var horizontal: Double { left + right }
    public var vertical: Double { top + bottom }
}

extension Rect {
    public var size: Size { .init(width: width, height: height) }

    public static let zero = Rect(x: 0, y: 0, width: 0, height: 0)

    public func inset(by e: EdgeInsets) -> Rect {
        Rect(x: x + e.left, y: y + e.top, width: max(0, width - e.horizontal), height: max(0, height - e.vertical))
    }
}

public enum Axis: Sendable {
    case horizontal, vertical
}

/// Where children sit across a stack (left/right in a `VStack`, top/bottom in an `HStack`).
public enum Alignment: Sendable {
    case start, center, end
    /// Fill the stack's whole width (VStack) or height (HStack).
    case stretch
}

/// Where children sit along a stack when they don't fill it.
public enum Justify: Sendable {
    case start, center, end
    /// First at the start, last at the end, the rest evenly between.
    case spaceBetween
}

/// Read and write access to a value that lives elsewhere, usually in an `@Observable` model:
/// `Binding(model, \.name)`.
@MainActor
public struct Binding<Value> {
    public let get: @MainActor () -> Value
    public let set: @MainActor (Value) -> Void

    public init(get: @escaping @MainActor () -> Value, set: @escaping @MainActor (Value) -> Void) {
        self.get = get; self.set = set
    }

    /// Binds to `object[keyPath: keyPath]`.
    public init<Object: AnyObject>(_ object: Object, _ keyPath: ReferenceWritableKeyPath<Object, Value>) {
        get = { object[keyPath: keyPath] }
        set = { object[keyPath: keyPath] = $0 }
    }

    /// A value that never changes (writes are ignored).
    public static func constant(_ value: Value) -> Binding {
        Binding(get: { value }, set: { _ in })
    }

    public var value: Value {
        get { get() }
        nonmutating set { set(newValue) }
    }
}

/// Colours, font and sizes the built-in controls use.
public struct Theme: Sendable, Equatable {
    public var font: Font = .default
    public var fontSize = 14.0
    public var cornerRadius = 6.0

    public var background = Color(hex: 0xF3F4F6)
    /// Cards, text fields: things on top of the background.
    public var surface = Color.white
    public var text = Color(hex: 0x1D2330)
    public var mutedText = Color(hex: 0x6B7280)
    public var accent = Color(hex: 0x3478F6)
    /// Text and marks on top of `accent`.
    public var onAccent = Color.white
    public var border = Color(hex: 0xD1D5DB)
    /// Secondary buttons, slider tracks, switches that are off.
    public var control = Color(hex: 0xE5E7EB)
    public var divider = Color(hex: 0xE5E7EB)
    public var focusRing = Color(hex: 0x3478F6, alpha: 0.55)

    public init() {}

    public static let light = Theme()

    public static func == (a: Theme, b: Theme) -> Bool {
        a.font === b.font && a.fontSize == b.fontSize && a.cornerRadius == b.cornerRadius
            && a.background == b.background && a.surface == b.surface && a.text == b.text
            && a.mutedText == b.mutedText && a.accent == b.accent && a.onAccent == b.onAccent
            && a.border == b.border && a.control == b.control && a.divider == b.divider && a.focusRing == b.focusRing
    }

    public static let dark: Theme = {
        var t = Theme()
        t.background = Color(hex: 0x16181D)
        t.surface = Color(hex: 0x23262D)
        t.text = Color(hex: 0xE8EAED)
        t.mutedText = Color(hex: 0x9AA0A6)
        t.accent = Color(hex: 0x5B9BFF)
        t.onAccent = Color(hex: 0x0B1220)
        t.border = Color(hex: 0x3A3F48)
        t.control = Color(hex: 0x343841)
        t.divider = Color(hex: 0x2E3238)
        t.focusRing = Color(hex: 0x5B9BFF, alpha: 0.6)
        return t
    }()
}
