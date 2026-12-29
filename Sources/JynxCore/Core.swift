// Platform-free basics shared by every Jynx module. No Foundation.

/// Timing for one frame, in seconds. Advance what moves by `step`.
public struct FrameTime: Sendable {
    /// Time since the previous frame, however long ago that was: an `.onDemand` app may have
    /// been idle for minutes. See `step`.
    public var delta: Double
    /// Whether `delta` is the ordinary time from one frame to the next, with frames coming all along
    /// (`.continuous`, or an animation token held). False for the first of such frames, for frames
    /// drawn on demand, and after a pause: a modal that stopped the app, a hidden browser
    /// tab, or anything else that took longer than `longestStep`.
    public var isContinuous: Bool
    /// Time since the first frame.
    public var elapsed: Double
    /// Frame counter, starting at 0.
    public var index: Int

    /// How far to advance animations and simulations: `delta` if `isContinuous`, otherwise 0, so
    /// that they start, and go on after a pause, from where they were.
    public var step: Double { isContinuous ? delta : 0 }

    /// A longer `delta` than this counts as a pause.
    public static let longestStep = 0.25

    public init(delta: Double, elapsed: Double, index: Int, isContinuous: Bool = true) {
        self.delta = delta; self.elapsed = elapsed; self.index = index; self.isContinuous = isContinuous
    }
}

/// Turns timestamps from the platform clock into `FrameTime` values.
public struct FrameClock: Sendable {
    private var start: Double?
    private var last: Double = 0
    private var index = 0

    public init() {}

    /// `now` is in seconds, from any monotonic clock. `isContinuous`: whether frames kept coming
    /// since the last (`FrameScheduler.isContinuing`).
    public mutating func tick(now: Double, isContinuous: Bool) -> FrameTime {
        let isFirst = self.start == nil
        let start = self.start ?? now
        if self.start == nil { self.start = now; last = now }
        let time = FrameTime(delta: now - last, elapsed: now - start, index: index,
                             isContinuous: isContinuous && !isFirst && now - last <= FrameTime.longestStep)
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
    /// The app's source file: its icon is `Assets/icon.png` in the same folder.
    package var sourceFile: String

    /// Leave `sourceFile` out: it is how the app's icon is found (see "Icon" in the README).
    public init(title: String = "Jynx", width: Int = 800, height: Int = 600, frames: FramePolicy = .onDemand,
                id: String? = nil, sourceFile: String = #filePath) {
        self.title = title; self.width = width; self.height = height; self.frames = frames
        self.id = id ?? AppConfig.slug(title)
        self.sourceFile = sourceFile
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
