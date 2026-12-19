// Platform-free basics shared by every Jynx module. No Foundation.

/// RGBA color, components 0...1, not premultiplied. Values are used as given, like CSS
/// colors: window and canvas surfaces are not sRGB, so no gamma conversion happens.
public struct Color: Hashable, Sendable {
    public var r, g, b, a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// `Color(hex: 0x3478F6)`: 0xRRGGBB, as in CSS.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255,
                  b: Double(hex & 0xFF) / 255, a: alpha)
    }

    /// The same color with alpha multiplied by `opacity`.
    public func opacity(_ opacity: Double) -> Color {
        Color(r: r, g: g, b: b, a: a * opacity)
    }

    public static let clear = Color(r: 0, g: 0, b: 0, a: 0)

    public static let black = Color(r: 0, g: 0, b: 0)
    public static let white = Color(r: 1, g: 1, b: 1)
}

/// Timing for one frame, in seconds.
public struct FrameTime: Sendable {
    /// Time since the previous frame.
    public var delta: Double
    /// Time since the first frame.
    public var elapsed: Double
    /// Frame counter, starting at 0.
    public var index: Int

    public init(delta: Double, elapsed: Double, index: Int) {
        self.delta = delta; self.elapsed = elapsed; self.index = index
    }
}

/// Turns timestamps from the platform clock into `FrameTime` values.
public struct FrameClock: Sendable {
    private var start: Double?
    private var last: Double = 0
    private var index = 0

    public init() {}

    /// `now` is in seconds, from any monotonic clock.
    public mutating func tick(now: Double) -> FrameTime {
        let start = self.start ?? now
        if self.start == nil { self.start = now; last = now }
        let time = FrameTime(delta: now - last, elapsed: now - start, index: index)
        last = now
        index += 1
        return time
    }
}

/// Window / page settings for an app.
public struct AppConfig: Sendable {
    public var title: String
    /// Initial window size in points (native). The browser canvas fills the page.
    public var width: Int
    public var height: Int
    /// When frames are drawn. The app can change it later through `FrameScheduler.policy`.
    public var frames: FramePolicy
    /// Names the app's saved state: its folder natively (`~/.local/share/<id>`), its key prefix
    /// in the browser's localStorage. Defaults to the title in lower case with dashes
    /// ("Jynx UI" -> "jynx-ui"); set it explicitly so renaming the app keeps its saves.
    public var id: String

    public init(title: String = "Jynx", width: Int = 800, height: Int = 600, frames: FramePolicy = .onDemand,
                id: String? = nil) {
        self.title = title; self.width = width; self.height = height; self.frames = frames
        self.id = id ?? AppConfig.slug(title)
    }

    /// Lower-case letters and digits, with a dash for each run of anything else.
    public static func slug(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            if scalar.isASCII, scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) {
                out.unicodeScalars.append(Unicode.Scalar(UInt8(scalar.value)).lowercasedASCII)
            } else if !out.isEmpty, !out.hasSuffix("-") {
                out += "-"
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "jynx-app" : out
    }
}

private extension Unicode.Scalar {
    var lowercasedASCII: Unicode.Scalar {
        ("A"..."Z").contains(self) ? Unicode.Scalar(value + 32)! : self
    }
}
