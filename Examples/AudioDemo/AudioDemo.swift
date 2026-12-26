import Jynx
import JynxUI2
import Observation

/// What the demo plays and the synth's settings.
@Observable @MainActor
final class DemoModel {
    let audio: Audio
    /// The synth's own group, inside master, to show groups beyond the built-in ones.
    let synth: AudioGroup

    var coin: Sound?
    var music: SoundPlayer?
    var error: String?

    var waveform: Waveform = .triangle
    var attack = 0.01
    var decay = 0.25
    var sustain = 0.6
    var release = 0.5
    var envelope: Envelope { Envelope(attack: attack, decay: decay, sustain: sustain, release: release) }

    /// Copied from the audio each frame (by `update`), as they aren't observable themselves.
    var musicPosition = 0.0
    var playingCount = 0

    /// Where effects play: -1 left to 1 right.
    var effectsPan = 0.0
    /// A drum from white noise, shaped by a short envelope.
    let snare = Sound.noise(duration: 0.5)
    /// The synth's notes sounding, by key code: each lets go when its key comes up.
    @ObservationIgnored var held: [String: SoundPlayer] = [:]

    init(_ audio: Audio) {
        self.audio = audio
        synth = audio.makeGroup("synth")
    }

    func playOrPause() {
        guard let music else { return }
        if music.state == .playing { music.pause() } else { music.play() }
    }

    func playCoin(rate: Double = 1) {
        guard let coin else { return }
        audio.play(coin, pan: effectsPan, rate: rate)
    }

    func playSnare() {
        audio.play(snare, volume: 0.5, pan: effectsPan, envelope: Envelope(attack: 0.001, decay: 0.12, sustain: 0, release: 0.05))
    }

    /// C major, each note held 0.6 s and then released.
    func playChord() {
        for semitones in [-9.0, -5, -2] {
            audio.play(Tone(waveform, note: semitones), for: 0.6, in: synth, volume: 0.25, envelope: envelope)
        }
    }

    /// Notes started one after another: each its own short note.
    func playArpeggio() {
        for (i, semitones) in [-9.0, -5, -2, 3].enumerated() {
            Task {
                try? await Task.sleep(for: .milliseconds(120 * i))
                audio.play(Tone(waveform, note: semitones), for: 0.1, in: synth, volume: 0.25, envelope: envelope)
            }
        }
    }
}

/// What the UI shows.
extension DemoModel {
    #if os(WASI)
    static let hint = "Click or press a key first: browsers don't let pages play sound before that."
    #else
    static let hint = "Music and effects are loaded from Assets; the synth's notes are made as it plays."
    #endif

    var status: String { error ?? (audio.isAvailable ? Self.hint : "No sound output found: nothing will play.") }
    var playing: String { "Playing: \(playingCount.counted("sound"))" }
    var areEffectsPaused: Bool {
        get { audio.effects.isPaused }
        set { audio.effects.isPaused = newValue; synth.isPaused = newValue }
    }

    var playTitle: String { music?.state == .playing ? "Pause" : "Play" }
    var speed: Double {
        get { music?.rate ?? 1 }
        set { music?.rate = newValue }
    }
    var speedText: String { "\(speed.formatted(decimals: 2))x" }
    var position: Double {
        get { musicPosition }
        set { music?.seek(to: newValue) }
    }
    var positionText: String { Self.seconds(position) }
    var panText: String { effectsPan.formatted(decimals: 2) }

    var attackText: String { Self.seconds(attack) }
    var decayText: String { Self.seconds(decay) }
    var sustainText: String { sustain.formatted(decimals: 2) }
    var releaseText: String { Self.seconds(release) }
    private static func seconds(_ time: Double) -> String { "\(time.formatted(decimals: 2)) s" }
}

extension AudioGroup {
    var volumeText: String { volume.percent() }
}

/// Sound in Jynx: a music loop (Ogg Vorbis) and a coin effect (WAV) loaded as assets, white
/// noise shaped into a drum, and a keyboard synth playing tones through an ADSR envelope.
/// Sliders set the volume of each group; muting or pausing a group covers everything in it.
@main
struct AudioDemo: App {
    static let config = AppConfig(title: "Audio Demo", width: 980, height: 680, frames: .continuous)

    /// Keyboard keys -> semitones above middle C: the home row plays white keys, the row above
    /// the black ones, as on a piano.
    static let keys: [String: Double] = [
        "KeyA": 0, "KeyW": 1, "KeyS": 2, "KeyE": 3, "KeyD": 4, "KeyF": 5, "KeyT": 6, "KeyG": 7,
        "KeyY": 8, "KeyH": 9, "KeyU": 10, "KeyJ": 11, "KeyK": 12,
    ]

    let context: AppContext
    let model: DemoModel
    let layout: Layout<DemoModel>

    init(context: AppContext) {
        self.context = context
        let model = DemoModel(context.audio)
        self.model = model

        let assets = Assets(context)
        Task {
            do {
                model.coin = try await assets.sound("coin.wav")
                model.music = SoundPlayer(try await assets.sound("music.ogg"), in: .music, volume: 0.8, loops: true)
            } catch {
                model.error = "\(error)"
            }
        }

        layout = Layout(model, style: .app(.dark), .vStack(.page, [
            .text("Audio", .title),
            .text(\.status, .info),
            .hStack(.page, alignment: .start, [
                .card("Groups", [
                    .grid(columns: 4, .group("Master", \.audio.master) + .group("Music", \.audio.music)
                          + .group("Effects", \.audio.effects) + .group("Synth", \.synth)).tag(.rows),
                    .hStack([.toggle(\.areEffectsPaused, look: .switch), .text("Pause effects and synth (the music goes on)")]),
                    .text(\.playing, .info),
                ]).hStretch(),
                .vStack(.page, [
                    .card("Music (music.ogg, looping)", [
                        .hStack([
                            .button(\.playTitle) { $0.playOrPause() },
                            .button("Stop (fade 1 s)", .secondary) { $0.music?.stop(fadeOut: 1) },
                            .button("Restart", .secondary) { $0.music?.restart() },
                        ]),
                        .grid(columns: 3, .slider("Speed", \.speed, in: 0.5...2, step: 0.05, \.speedText)
                              + .slider("Position", \.position, in: 0...4, \.positionText)).tag(.rows),
                    ]),
                    .card("Effects", [
                        .hStack([
                            .button("Coin") { $0.playCoin() },
                            .button("Coin, random pitch", .secondary) { $0.playCoin(rate: .random(in: 0.7...1.6)) },
                            .button("Snare", .secondary) { $0.playSnare() },
                        ]),
                        .grid(columns: 3, .slider("Pan", \.effectsPan, in: -1...1, step: 0.1, \.panText)).tag(.rows),
                    ]),
                ]).hStretch(),
            ]),
            .card("Synth: keys A to K play notes, W E T Y U the sharps. Hold for the sustain; let go for the release.", [
                .choice([("Sine", .sine), ("Triangle", .triangle), ("Square", .square), ("Sawtooth", .sawtooth)], selection: \.waveform),
                .grid(columns: 3, .slider("Attack", \.attack, in: 0...1, step: 0.01, \.attackText)
                      + .slider("Decay", \.decay, in: 0...1, step: 0.01, \.decayText)
                      + .slider("Sustain", \.sustain, in: 0...1, step: 0.05, \.sustainText)
                      + .slider("Release", \.release, in: 0...2, step: 0.05, \.releaseText)).tag(.rows),
                .hStack([
                    .button("Play a chord", .secondary) { $0.playChord() },
                    .button("Arpeggio", .secondary) { $0.playArpeggio() },
                ]),
            ]),
        ]).tag(.margin))
        layout.show(in: context)
    }

    mutating func update(_ time: FrameTime) {
        model.musicPosition = model.music?.position ?? 0
        model.playingCount = model.audio.activePlayers.count
        layout.arrange(filling: context)
    }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: Theme.dark.background) { _ in }
    }

    mutating func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .keyDown(let key):
            guard let semitones = Self.keys[key.code] else { return false }
            if model.held[key.code] == nil {  // not a repeat of a key already down
                let note = SoundPlayer(Tone(model.waveform, note: semitones - 9), in: model.synth, volume: 0.25,
                                       envelope: model.envelope)
                note.play()
                model.held[key.code] = note
            }
            return true
        case .keyUp(let key):
            guard let note = model.held.removeValue(forKey: key.code) else { return false }
            note.stop()
            return true
        case .focusLost:
            // Key-ups may never come now.
            for note in model.held.values { note.stop() }
            model.held.removeAll()
            return false
        default:
            return false
        }
    }}

@MainActor
extension [UIElement<DemoModel>] {
    /// A row about a group of sounds.
    static func group(_ title: String, _ group: KeyPath<DemoModel, AudioGroup>) -> Self {
        [
            .text(title),
            .slider(group.appending(path: \.volume)),
            .text(group.appending(path: \.volumeText)).hAlign(.end).frame(width: 40),
            .hStack([.toggle(group.appending(path: \.isMuted)), .text("Mute")]),
        ]
    }

    /// A row with a slider between its name and its value.
    static func slider(_ title: String, _ value: ReferenceWritableKeyPath<DemoModel, Double>, in range: ClosedRange<Double>,
                       step: Double? = nil, _ text: KeyPath<DemoModel, String>) -> Self {
        [.text(title), .slider(value, in: range, step: step), .text(text).hAlign(.end).frame(width: 56)]
    }
}

extension UIElement<DemoModel> {
    static func card(_ title: String, _ content: [UIElement]) -> UIElement {
        .vStack(.card, [.text(title, .cardTitle)] + content)
    }
}

extension StyleTag {
    static let margin = StyleTag("margin")
    /// Cards beside or under each other.
    static let page = StyleTag("page")
    static let card = StyleTag("card")
    static let cardTitle = StyleTag("cardTitle")
    static let title = StyleTag("title")
    static let info = StyleTag("info")
    /// Settings under each other, in columns.
    static let rows = StyleTag("rows")
}

extension StyleSheet {
    static func app(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(theme)
        sheet.add(.margin) { $0.padding = EdgeInsets(all: 20) }
        sheet.add(.page) { $0.gap = Size(width: 16, height: 16) }
        sheet.add(.card) {
            $0.padding = EdgeInsets(all: 14)
            $0.gap.height = 10
            $0.fill = theme.surface
            $0.outline = Outline(theme.border)
            $0.cornerRadius = 10
        }
        sheet.add(.cardTitle) { $0.text.size = 15 }
        sheet.add(.title) { $0.text.size = 24 }
        sheet.add(.info) { $0.text.color = theme.mutedText }
        sheet.add(.rows) { $0.gap = Size(width: 12, height: 8) }
        return sheet
    }
}
