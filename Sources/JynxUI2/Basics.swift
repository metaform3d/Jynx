import Jynx

/// Space around an element, in points.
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

public enum Axis: Sendable {
    case horizontal, vertical
}

/// Where children sit across a stack (left/right in a `VStack`, top/bottom in an `HStack`).
public enum Alignment: Sendable {
    case start, center, end
    /// Fill the stack's whole width (VStack) or height (HStack).
    case stretch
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
