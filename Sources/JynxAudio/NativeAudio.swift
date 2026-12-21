// Native sound output: SDL3's audio device, fed by `Mixer` on SDL's audio thread.
#if canImport(CSDL3)
import CSDL3
import Synchronization

/// The mixer, shared by the main actor (changes) and the audio thread (rendering).
final class MixerBox: Sendable {
    let mixer: Mutex<Mixer>
    init(outputRate: Double) { mixer = Mutex(Mixer(outputRate: outputRate)) }
}

@MainActor
final class NativeAudio: AudioBackend {
    static let outputRate = 48_000
    let box = MixerBox(outputRate: Double(NativeAudio.outputRate))
    var voicesEnded: (@MainActor ([UInt64]) -> Void)?
    private var stream: OpaquePointer?
    private var failed = false

    var isAvailable: Bool { !failed }

    /// Opens the default output device the first time something plays. SDL converts the
    /// mixer's stereo floats to whatever the device takes.
    private func openDevice() -> Bool {
        if stream != nil { return true }
        if failed { return false }
        guard SDL_InitSubSystem(SDL_InitFlags(0x10)) else {  // SDL_INIT_AUDIO (its macro doesn't import)
            print("Jynx: no sound: \(String(cString: SDL_GetError()))")
            failed = true
            return false
        }
        var spec = SDL_AudioSpec(format: SDL_AUDIO_F32LE, channels: 2, freq: Int32(Self.outputRate))
        let userdata = Unmanaged.passRetained(box).toOpaque()  // kept for the life of the process
        guard let stream = SDL_OpenAudioDeviceStream(0xFFFF_FFFF, &spec, feedDevice, userdata) else {  // default playback device
            print("Jynx: no sound: \(String(cString: SDL_GetError()))")
            Unmanaged<MixerBox>.fromOpaque(userdata).release()
            failed = true
            return false
        }
        self.stream = stream
        _ = SDL_ResumeAudioStreamDevice(stream)
        return true
    }

    func setGroup(_ id: Int, parent: Int?, gain: Double, paused: Bool) {
        box.mixer.withLock { $0.setGroup(id, parent: parent, gain: gain, paused: paused) }
    }

    func start(_ id: UInt64, source: AudioSource, group: Int, settings: VoiceSettings,
               envelope: Envelope, releaseAt: Double?, offset: Double) -> Bool {
        guard openDevice() else { return false }
        let mixerSource: Mixer.Source
        switch source {
        case .sound(let sound):
            guard let pcm = sound.pcm else { return false }
            mixerSource = .pcm(pcm)
        case .tone(let tone):
            mixerSource = .tone(tone.waveform, frequency: tone.frequency)
        }
        let voice = Mixer.Voice(id: id, source: mixerSource, group: group, volume: settings.volume, pan: settings.pan,
                                rate: settings.rate, loops: settings.loops, envelope: envelope, releaseAt: releaseAt, offset: offset)
        box.mixer.withLock { $0.start(voice) }
        return true
    }

    func update(_ id: UInt64, _ settings: VoiceSettings) {
        box.mixer.withLock { $0.update(id, volume: settings.volume, pan: settings.pan, rate: settings.rate, loops: settings.loops) }
    }

    func setPaused(_ id: UInt64, _ paused: Bool) {
        box.mixer.withLock { $0.setPaused(id, paused) }
    }

    func release(_ id: UInt64, fade: Double) {
        box.mixer.withLock { $0.release(id, fade: fade) }
    }

    func seek(_ id: UInt64, to seconds: Double) {
        box.mixer.withLock { $0.seek(id, to: seconds) }
    }

    func position(_ id: UInt64) -> Double? {
        box.mixer.withLock { $0.position(id) }
    }
}

/// SDL's audio thread asks for more sound: mix it, and tell the main actor what finished.
private let feedDevice: SDL_AudioStreamCallback = { userdata, stream, additional, _ in
    guard let userdata, additional > 0 else { return }
    let box = Unmanaged<MixerBox>.fromOpaque(userdata).takeUnretainedValue()
    let frames = (Int(additional) + 7) / 8  // stereo 32-bit floats: 8 bytes a frame
    let ended = box.mixer.withLock { mixer in
        mixer.render(frames: frames)
        mixer.output.withUnsafeBytes { _ = SDL_PutAudioStreamData(stream, $0.baseAddress, Int32($0.count)) }
        return mixer.takeEnded()
    }
    if !ended.isEmpty {
        Task { @MainActor in Audio.shared.backend.voicesEnded?(ended) }
    }
}
#endif
