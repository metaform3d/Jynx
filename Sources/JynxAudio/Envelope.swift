/// How a sound's loudness moves over a note: it rises over `attack` seconds to full level,
/// falls over `decay` seconds to the `sustain` level (0...1) and holds there while the note
/// is held, then falls to silence over `release` seconds once it's let go (`SoundPlayer.stop`,
/// or the end of `play(for:)`). All the ramps are linear.
///
///     let pluck = Envelope(attack: 0.005, decay: 0.3, sustain: 0, release: 0.1)
///     let pad = Envelope(attack: 0.4, decay: 0.2, sustain: 0.7, release: 1.2)
public struct Envelope: Sendable, Equatable {
    public var attack: Double
    public var decay: Double
    public var sustain: Double
    public var release: Double

    public init(attack: Double = 0, decay: Double = 0, sustain: Double = 1, release: Double = 0) {
        self.attack = max(0, attack)
        self.decay = max(0, decay)
        self.sustain = min(max(sustain, 0), 1)
        self.release = max(0, release)
    }

    /// Full level at once and while held, silent at once when released (apart from a few
    /// milliseconds of fade to avoid a click). What a player uses when it has no envelope.
    public static let none = Envelope()

    /// The shortest fade to silence: stopping any quicker clicks.
    public static let minimumFade = 0.005

    /// The level `held` seconds after the note started, while it's still held.
    public func level(held: Double) -> Double {
        if held < attack { return max(0, held) / attack }
        let decaying = held - attack
        if decaying < decay { return 1 + (sustain - 1) * decaying / decay }
        return sustain
    }

    /// The level `elapsed` seconds into a release that started at `level` and lasts `duration`.
    static func releaseLevel(from level: Double, elapsed: Double, duration: Double) -> Double {
        elapsed >= duration ? 0 : level * (1 - elapsed / duration)
    }

    /// The rest of the envelope from `held` seconds in, as linear ramps for a scheduler: the
    /// level to start at, then each point to ramp to (seconds from now, level). With
    /// `releaseAt` (held time at which the note is let go), it ends in silence after the release.
    func ramps(held: Double, releaseAt: Double? = nil) -> (start: Double, points: [(time: Double, level: Double)]) {
        let start = level(held: min(held, releaseAt ?? held))
        var points: [(time: Double, level: Double)] = []
        let end = releaseAt ?? .infinity
        // Corners of the attack and decay still ahead, cut short by the release.
        for corner in [attack, attack + decay] where corner > held && corner < end {
            points.append((corner - held, level(held: corner)))
        }
        if let releaseAt {
            let from = max(releaseAt, held)
            if from > held { points.append((from - held, level(held: from))) }
            points.append((from - held + max(release, Self.minimumFade), 0))
        }
        return (start, points)
    }
}
