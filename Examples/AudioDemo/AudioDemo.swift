import Jynx
import Observation

/// What the demo plays and the synth's settings.
@Observable @MainActor
final class DemoModel {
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

    let model = DemoModel()
    let audio: Audio
    /// The synth's own group, inside master, to show groups beyond the built-in ones.
    let synth: AudioGroup

    init(context: AppContext) {
        audio = context.audio
        synth = audio.makeGroup("synth")
        let (model, audio, synth) = (model, audio, synth)

        let assets = Assets(context)
        Task {
            do {
                model.coin = try await assets.sound("coin.wav")
                model.music = SoundPlayer(try await assets.sound("music.ogg"), in: .music, volume: 0.8, loops: true)
            } catch {
                model.error = "\(error)"
            }
        }

        context.addLayer(UILayer(context: context, theme: .dark) {
            VStack(spacing: 16) {
                Label("Audio").font(size: 24)
                Label { model.error ?? (audio.isAvailable ? Self.hint : "No sound output found: nothing will play.") }
                    .wrap().foreground(\.mutedText)
                HStack(spacing: 16, alignment: .start) {
                    Self.card("Groups") {
                        Grid(columns: [.auto, .flex(), .fixed(40, alignment: .end), .auto]) {
                            for (title, group) in [("Master", audio.master), ("Music", audio.music),
                                                   ("Effects", audio.effects), ("Synth", synth)] {
                                Label(title)
                                Slider(value: Binding(group, \.volume))
                                Label { "\(Int((group.volume * 100).rounded()))%" }
                                Toggle("Mute", isOn: Binding(group, \.isMuted))
                            }
                        }
                        Toggle("Pause effects and synth (the music goes on)", isOn: Binding(
                            get: { audio.effects.isPaused },
                            set: { audio.effects.isPaused = $0; synth.isPaused = $0 }), style: .switch)
                        Label { "Sounds playing: \(model.playingCount)" }.foreground(\.mutedText)
                    }.flex()
                    VStack(spacing: 16) {
                        Self.card("Music (music.ogg, looping)") {
                            HStack {
                                Button(title: { model.music?.state == .playing ? "Pause" : "Play" }) {
                                    guard let music = model.music else { return }
                                    if music.state == .playing { music.pause() } else { music.play() }
                                }
                                Button("Stop (fade 1 s)", style: .secondary) { model.music?.stop(fadeOut: 1) }
                                Button("Restart", style: .secondary) { model.music?.restart() }
                            }
                            Grid(columns: [.auto, .flex(), .fixed(48, alignment: .end)]) {
                                Label("Speed")
                                Slider(value: Binding(get: { model.music?.rate ?? 1 }, set: { model.music?.rate = $0 }),
                                       in: 0.5...2, step: 0.05)
                                Label { "\(Self.format(model.music?.rate ?? 1))x" }
                                Label("Position")
                                Slider(value: Binding(get: { model.musicPosition }, set: { model.music?.seek(to: $0) }),
                                       in: 0...4)
                                Label { "\(Self.format(model.musicPosition)) s" }
                            }
                        }
                        Self.card("Effects") {
                            HStack {
                                Button("Coin") { Self.coin(model, audio: audio, rate: 1) }
                                Button("Coin, random pitch", style: .secondary) {
                                    Self.coin(model, audio: audio, rate: Double.random(in: 0.7...1.6))
                                }
                                Button("Snare", style: .secondary) {
                                    audio.play(model.snare, volume: 0.5, pan: model.effectsPan,
                                               envelope: Envelope(attack: 0.001, decay: 0.12, sustain: 0, release: 0.05))
                                }
                            }
                            Grid(columns: [.auto, .flex(), .fixed(48, alignment: .end)]) {
                                Label("Pan")
                                Slider(value: Binding(model, \.effectsPan), in: -1...1, step: 0.1)
                                Label { Self.format(model.effectsPan) }
                            }
                        }
                    }.flex()
                }
                Self.card("Synth: keys A to K play notes, W E T Y U the sharps. Hold for the sustain; let go for the release.") {
                    Choice([("Sine", Waveform.sine), ("Triangle", .triangle), ("Square", .square), ("Sawtooth", .sawtooth)],
                           selection: Binding(model, \.waveform))
                    Grid(columns: [.auto, .flex(), .fixed(56, alignment: .end)]) {
                        Label("Attack"); Slider(value: Binding(model, \.attack), in: 0...1, step: 0.01); Label { "\(Self.format(model.attack)) s" }
                        Label("Decay"); Slider(value: Binding(model, \.decay), in: 0...1, step: 0.01); Label { "\(Self.format(model.decay)) s" }
                        Label("Sustain"); Slider(value: Binding(model, \.sustain), in: 0...1, step: 0.05); Label { Self.format(model.sustain) }
                        Label("Release"); Slider(value: Binding(model, \.release), in: 0...2, step: 0.05); Label { "\(Self.format(model.release)) s" }
                    }
                    HStack {
                        Button("Play a chord", style: .secondary) {
                            // C major, each note held 0.6 s and then released.
                            for semitones in [-9.0, -5, -2] {
                                audio.play(Tone(model.waveform, note: semitones), for: 0.6, in: synth, volume: 0.25,
                                           envelope: model.envelope)
                            }
                        }
                        Button("Arpeggio", style: .secondary) {
                            // Notes started one after another: each its own short note.
                            for (i, semitones) in [-9.0, -5, -2, 3].enumerated() {
                                Task {
                                    try? await Task.sleep(for: .milliseconds(120 * i))
                                    audio.play(Tone(model.waveform, note: semitones), for: 0.1, in: synth, volume: 0.25,
                                               envelope: model.envelope)
                                }
                            }
                        }
                    }
                }
            }.padding(20)
        })
    }

    #if os(WASI)
    static let hint = "Click or press a key first: browsers don't let pages play sound before that."
    #else
    static let hint = "Music and effects are loaded from Assets; the synth's notes are made as it plays."
    #endif

    static func card(_ title: String, @NodeBuilder _ content: () -> [Node]) -> Node {
        VStack(spacing: 10, children: [Label(title).font(size: 15)] + content())
            .padding(14).background(\.surface, cornerRadius: 10).border(\.border)
    }

    static func coin(_ model: DemoModel, audio: Audio, rate: Double) {
        guard let coin = model.coin else { return }
        audio.play(coin, pan: model.effectsPan, rate: rate)
    }

    mutating func update(_ time: FrameTime) {
        model.musicPosition = model.music?.position ?? 0
        model.playingCount = audio.activePlayers.count
    }

    mutating func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .keyDown(let key):
            guard let semitones = Self.keys[key.code] else { return false }
            if model.held[key.code] == nil {  // not a repeat of a key already down
                let note = SoundPlayer(Tone(model.waveform, note: semitones - 9), in: synth, volume: 0.25,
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
    }

    /// Up to two decimal places.
    static func format(_ value: Double) -> String {
        let hundredths = Int((value * 100).rounded())
        let sign = hundredths < 0 ? "-" : ""
        let whole = abs(hundredths) / 100, rest = abs(hundredths) % 100
        return rest == 0 ? "\(sign)\(whole)" : "\(sign)\(whole).\(rest < 10 ? "0" : "")\(rest)"
    }
}
