import JynxCore
import Observation

/// The app's sound output: plays `Sound`s and `Tone`s through `AudioGroup`s. There's one,
/// shared by everything in the process (an app and the apps it embeds), as `context.audio`
/// or `Audio.shared`.
///
///     let laser = try await assets.sound("laser.wav")
///     context.audio.play(laser)                                 // fire and forget, in .effects
///     let music = context.audio.play(theme, in: .music, loops: true)
///     music.pause()
///     AudioGroup.effects.volume = 0.5                           // all effects, half as loud
///
/// The output device opens when the first sound plays. In the browser, sound starts after the
/// person first clicks, taps or presses a key on the page (browsers don't allow it before):
/// what plays before then starts at that moment.
@MainActor
public final class Audio {
    public static let shared = Audio()

    let backend: any AudioBackend

    /// Everything: the other groups are inside it.
    public let master: AudioGroup
    /// Background music.
    public let music: AudioGroup
    /// Sound effects from the game or app's world. Where sounds play unless told otherwise.
    public let effects: AudioGroup
    /// Clicks, beeps and other feedback from controls and menus.
    public let interface: AudioGroup
    /// Dialogue and narration.
    public let speech: AudioGroup
    /// Background sound of a place: wind, crowds, machinery.
    public let ambience: AudioGroup

    private var groupCount = 0
    private var voiceCount: UInt64 = 0
    /// Players with a voice sounding (playing, paused or stopping), kept alive until it ends.
    private var playing: [UInt64: SoundPlayer] = [:]

    private init() {
        #if os(WASI)
        backend = WebAudio() ?? SilentAudio()
        #elseif canImport(CSDL3)
        backend = NativeAudio()
        #else
        backend = SilentAudio()
        #endif
        func make(_ name: String, in parent: AudioGroup?, id: Int) -> AudioGroup {
            AudioGroup(name: name, parent: parent, id: id)
        }
        master = make("master", in: nil, id: 0)
        music = make("music", in: master, id: 1)
        effects = make("effects", in: master, id: 2)
        interface = make("interface", in: master, id: 3)
        speech = make("speech", in: master, id: 4)
        ambience = make("ambience", in: master, id: 5)
        groupCount = 6
        for group in [master, music, effects, interface, speech, ambience] { group.sync(backend) }
        backend.voicesEnded = { [unowned self] in voicesEnded($0) }
    }

    /// Whether sound can be played: false if there's no output device (natively, known once
    /// the first sound tries to open it), or in the browser no Web Audio. Playing then does
    /// nothing, and players stay stopped.
    public var isAvailable: Bool { backend.isAvailable }

    /// A new group inside `parent` (`master` if nil), for finer control: footsteps inside
    /// effects, say, to turn them down without the rest.
    public func makeGroup(_ name: String, in parent: AudioGroup? = nil) -> AudioGroup {
        let group = AudioGroup(name: name, parent: parent ?? master, id: groupCount)
        groupCount += 1
        group.sync(backend)
        return group
    }

    /// Plays `sound` now and returns its player, for controlling it while it plays. Nothing
    /// needs to keep the player: it lives until the sound ends.
    @discardableResult
    public func play(_ sound: Sound, in group: AudioGroup? = nil, volume: Double = 1, pan: Double = 0,
                     rate: Double = 1, loops: Bool = false, envelope: Envelope? = nil) -> SoundPlayer {
        let player = SoundPlayer(sound, in: group ?? effects, volume: volume, pan: pan, rate: rate, loops: loops, envelope: envelope)
        player.play()
        return player
    }

    /// Plays `tone` now: for `duration` seconds and then its envelope's release, or until its
    /// player is stopped if `duration` is nil.
    @discardableResult
    public func play(_ tone: Tone, for duration: Double? = nil, in group: AudioGroup? = nil, volume: Double = 1,
                     pan: Double = 0, rate: Double = 1, envelope: Envelope? = nil) -> SoundPlayer {
        let player = SoundPlayer(tone, in: group ?? effects, volume: volume, pan: pan, rate: rate, envelope: envelope)
        if let duration { player.play(for: duration) } else { player.play() }
        return player
    }

    /// Stops every sound in `group` and the groups inside it (everything, by default).
    public func stopAll(in group: AudioGroup? = nil, fadeOut: Double? = nil) {
        let group = group ?? master
        for player in activePlayers where player.group.isInside(group) {
            player.stop(fadeOut: fadeOut)
        }
    }

    /// Players with a sound going (playing, paused or fading out).
    public var activePlayers: [SoundPlayer] {
        var seen = Set<ObjectIdentifier>()
        return playing.keys.sorted().compactMap { id in
            guard let player = playing[id], seen.insert(ObjectIdentifier(player)).inserted else { return nil }
            return player
        }
    }

    // MARK: For SoundPlayer

    func startVoice(for player: SoundPlayer, envelope: Envelope, releaseAt: Double?, offset: Double) -> UInt64? {
        voiceCount += 1
        let id = voiceCount
        guard backend.start(id, source: player.source, group: player.group.id, settings: player.settings,
                            envelope: envelope, releaseAt: releaseAt, offset: offset) else { return nil }
        playing[id] = player
        return id
    }

    private func voicesEnded(_ ids: [UInt64]) {
        for id in ids {
            playing.removeValue(forKey: id)?.voiceEnded(id)
        }
    }
}

/// A volume control for a kind of sound: music, effects, speech... Every sound plays in one.
/// Groups nest: a sound's loudness is its own volume times its group's and every group's
/// around it, up to `master`. Use them for settings sliders, for muting, and for pausing the
/// game's sounds while a menu's keep going.
///
/// The usual ones are `Audio`'s properties, also reachable as `.music`, `.effects` and so on
/// where a group is expected. `Audio.makeGroup` makes more.
@MainActor @Observable
public final class AudioGroup {
    public let name: String
    /// The group this one is inside (nil only for `master`).
    public let parent: AudioGroup?
    @ObservationIgnored let id: Int

    /// 0 is silent, 1 as recorded. Changes are smoothed over a few milliseconds, so a slider
    /// can drive it without clicks.
    public var volume = 1.0 { didSet { sync() } }
    /// Silent, without changing `volume`.
    public var isMuted = false { didSet { sync() } }
    /// Holds every sound in the group (and the groups inside it) where it is, until unpaused.
    /// Sounds fading out after `stop` still finish.
    public var isPaused = false { didSet { sync() } }

    init(name: String, parent: AudioGroup?, id: Int) {
        self.name = name
        self.parent = parent
        self.id = id
    }

    /// How loud the group is in the end: its volume times its parents', 0 if any is muted.
    public var effectiveVolume: Double {
        (isMuted ? 0 : volume) * (parent?.effectiveVolume ?? 1)
    }

    /// Whether this is `group` or inside it.
    public func isInside(_ group: AudioGroup) -> Bool {
        var current: AudioGroup? = self
        while let g = current {
            if g === group { return true }
            current = g.parent
        }
        return false
    }

    /// Stops every sound in the group and the groups inside it.
    public func stopAll(fadeOut: Double? = nil) {
        Audio.shared.stopAll(in: self, fadeOut: fadeOut)
    }

    func sync(_ backend: (any AudioBackend)? = nil) {
        (backend ?? Audio.shared.backend).setGroup(id, parent: parent?.id, gain: isMuted ? 0 : max(0, volume), paused: isPaused)
    }

    public static var master: AudioGroup { Audio.shared.master }
    public static var music: AudioGroup { Audio.shared.music }
    public static var effects: AudioGroup { Audio.shared.effects }
    public static var interface: AudioGroup { Audio.shared.interface }
    public static var speech: AudioGroup { Audio.shared.speech }
    public static var ambience: AudioGroup { Audio.shared.ambience }
}

/// What a `SoundPlayer` plays.
public enum AudioSource {
    case sound(Sound)
    case tone(Tone)
}

/// Plays one sound or tone, with control while it plays: pause, stop, seek, and volume, pan
/// and rate that can change at any time. Make one to keep (music, an engine's hum), or get
/// one from `Audio.play`. It plays its source once at a time: for overlapping copies of a
/// sound, use one player each (`Audio.play` makes a new one every call).
///
/// With an `Envelope`, `play` starts the note's attack and `stop` its release, so a held key
/// can play a tone until it's let go:
///
///     let note = SoundPlayer(Tone(.triangle, note: 0), envelope: Envelope(attack: 0.02, release: 0.3))
///     note.play()   // key down
///     note.stop()   // key up: fades out over 0.3 s
@MainActor @Observable
public final class SoundPlayer {
    public enum State: Sendable, Equatable {
        case stopped
        case playing
        /// Held where it was by `pause`; `play` carries on from there.
        case paused
        /// Fading out after `stop` (the envelope's release); stopped once silent.
        case stopping
    }

    public let source: AudioSource
    public let group: AudioGroup
    public private(set) var state: State = .stopped

    /// 0 is silent, 1 as recorded (more is allowed, but can distort).
    public var volume: Double { didSet { pushSettings() } }
    /// -1 is fully left, 0 centred, 1 fully right.
    public var pan: Double { didSet { pushSettings() } }
    /// Playback speed, which also shifts the pitch: 2 is twice as fast and an octave up.
    /// For a tone, a multiple of its frequency.
    public var rate: Double { didSet { pushSettings() } }
    /// Whether a sound starts again from the beginning when it reaches the end (tones always
    /// go on).
    public var loops: Bool { didSet { pushSettings() } }
    /// Shapes the loudness of each note: used from the next `play`. Nil plays at full level
    /// at once, with a few milliseconds' fade when stopped.
    public var envelope: Envelope?

    /// Called when the sound ends: at its end, or once silent after `stop`. Not when it's
    /// restarted, and not when nothing could play (`Audio.isAvailable` false).
    @ObservationIgnored public var onFinish: (@MainActor () -> Void)?

    @ObservationIgnored private var voice: UInt64?

    public init(_ sound: Sound, in group: AudioGroup? = nil, volume: Double = 1, pan: Double = 0,
                rate: Double = 1, loops: Bool = false, envelope: Envelope? = nil) {
        source = .sound(sound)
        self.group = group ?? Audio.shared.effects
        self.volume = volume; self.pan = pan; self.rate = rate; self.loops = loops
        self.envelope = envelope
    }

    public init(_ tone: Tone, in group: AudioGroup? = nil, volume: Double = 1, pan: Double = 0,
                rate: Double = 1, envelope: Envelope? = nil) {
        source = .tone(tone)
        self.group = group ?? Audio.shared.effects
        self.volume = volume; self.pan = pan; self.rate = rate; loops = true
        self.envelope = envelope
    }

    /// Playing, or fading out after `stop`.
    public var isPlaying: Bool { state == .playing || state == .stopping }

    /// Starts playing, or carries on if paused. Does nothing if already playing; if it's
    /// fading out, starts again (the fading note finishes alongside).
    public func play() {
        switch state {
        case .playing: return
        case .paused: resume()
        case .stopped, .stopping: start(releaseAt: nil, offset: 0)
        }
    }

    /// Starts from the beginning (or `offset` seconds in), whatever it was doing, and lets go
    /// after `duration` seconds: the envelope's release follows, then it stops. Handy for
    /// notes of a set length and for sounds that should be cut short.
    public func play(for duration: Double, from offset: Double = 0) {
        start(releaseAt: max(0, duration), offset: offset)
    }

    /// Starts from the beginning (or `offset` seconds in), whatever it was doing.
    public func restart(from offset: Double = 0) {
        start(releaseAt: nil, offset: offset)
    }

    /// Holds the sound where it is; `play` carries on. Only while playing.
    public func pause() {
        guard state == .playing, let voice else { return }
        state = .paused
        Audio.shared.backend.setPaused(voice, true)
    }

    /// Lets the sound go: it fades out over the envelope's release (or `fadeOut` seconds),
    /// then stops. Paused, it stops at once.
    public func stop(fadeOut: Double? = nil) {
        guard let voice, state != .stopped else { return }
        let fade = fadeOut ?? envelope?.release ?? 0
        state = .stopping
        Audio.shared.backend.release(voice, fade: fade)
    }

    /// Seconds into the sound (for a tone, seconds played), 0 when stopped.
    public var position: Double {
        guard let voice else { return 0 }
        return Audio.shared.backend.position(voice) ?? 0
    }

    /// Jumps to `seconds` into the sound. Does nothing for a tone, or when stopped.
    public func seek(to seconds: Double) {
        guard let voice else { return }
        Audio.shared.backend.seek(voice, to: seconds)
    }

    var settings: VoiceSettings {
        VoiceSettings(volume: volume, pan: pan, rate: rate, loops: loops)
    }

    private func start(releaseAt: Double?, offset: Double) {
        if let old = voice, state == .playing || state == .paused {
            voice = nil  // first: its end isn't this player's finish
            Audio.shared.backend.release(old, fade: 0)  // the old note stops quickly, without a click
        }
        voice = Audio.shared.startVoice(for: self, envelope: envelope ?? .none, releaseAt: releaseAt, offset: offset)
        state = voice == nil ? .stopped : .playing
    }

    private func resume() {
        guard let voice else { return }
        state = .playing
        Audio.shared.backend.setPaused(voice, false)
    }

    private func pushSettings() {
        guard let voice else { return }
        Audio.shared.backend.update(voice, settings)
    }

    /// From `Audio`: a voice of this player's has ended (maybe an earlier one, replaced since).
    func voiceEnded(_ id: UInt64) {
        guard id == voice else { return }
        voice = nil
        state = .stopped
        onFinish?()
    }
}

struct VoiceSettings: Equatable {
    var volume: Double
    var pan: Double
    var rate: Double
    var loops: Bool
}

/// What `Audio` needs from a platform's sound output.
@MainActor
protocol AudioBackend: AnyObject {
    var isAvailable: Bool { get }
    /// Called with voices that have finished (reached their end, or faded out).
    var voicesEnded: (@MainActor ([UInt64]) -> Void)? { get set }
    func setGroup(_ id: Int, parent: Int?, gain: Double, paused: Bool)
    /// False if nothing can play.
    func start(_ id: UInt64, source: AudioSource, group: Int, settings: VoiceSettings,
               envelope: Envelope, releaseAt: Double?, offset: Double) -> Bool
    func update(_ id: UInt64, _ settings: VoiceSettings)
    func setPaused(_ id: UInt64, _ paused: Bool)
    /// Fades out over `fade` seconds (at least `Envelope.minimumFade`), then ends. Ends at once
    /// if the voice is paused.
    func release(_ id: UInt64, fade: Double)
    func seek(_ id: UInt64, to seconds: Double)
    func position(_ id: UInt64) -> Double?
}

/// No sound output: nothing plays.
@MainActor
final class SilentAudio: AudioBackend {
    var isAvailable: Bool { false }
    var voicesEnded: (@MainActor ([UInt64]) -> Void)?
    func setGroup(_ id: Int, parent: Int?, gain: Double, paused: Bool) {}
    func start(_ id: UInt64, source: AudioSource, group: Int, settings: VoiceSettings,
               envelope: Envelope, releaseAt: Double?, offset: Double) -> Bool { false }
    func update(_ id: UInt64, _ settings: VoiceSettings) {}
    func setPaused(_ id: UInt64, _ paused: Bool) {}
    func release(_ id: UInt64, fade: Double) {}
    func seek(_ id: UInt64, to seconds: Double) {}
    func position(_ id: UInt64) -> Double? { nil }
}
