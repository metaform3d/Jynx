import JynxCore

/// The native backend's software mixer: voices through groups into interleaved stereo floats.
/// Plain data with no platform calls, so tests can render it directly. The device's audio
/// thread calls `render` under a lock; the main actor changes it under the same lock.
///
/// The browser backend builds the same thing out of Web Audio nodes: the panning formulas
/// here are Web Audio's StereoPannerNode's, so both sound alike.
struct Mixer: Sendable {
    enum Source: Sendable {
        case pcm(PCM)
        case tone(Waveform, frequency: Double)
    }

    struct Voice: Sendable {
        let id: UInt64
        var source: Source
        var group: Int
        var volume: Double
        var pan: Double
        var rate: Double
        var loops: Bool
        var paused = false
        var envelope: Envelope
        /// Held time at which the note lets go by itself (`play(for:)`).
        var releaseAt: Double?

        /// Frames into the PCM (fractional), or the tone's phase (0..<1).
        var position = 0.0
        /// Seconds the note has been held, not counting pauses.
        var held = 0.0
        /// Seconds played, not counting pauses: a tone's position.
        var played = 0.0
        var release: (level: Double, elapsed: Double, duration: Double)?
        /// The output gains last block ended on (see `gains`), ramped from to avoid clicks.
        var lastGains: SIMD4<Float>?

        init(id: UInt64, source: Source, group: Int, volume: Double, pan: Double, rate: Double,
             loops: Bool, envelope: Envelope, releaseAt: Double?, offset: Double) {
            self.id = id; self.source = source; self.group = group
            self.volume = volume; self.pan = pan; self.rate = rate; self.loops = loops
            self.envelope = envelope; self.releaseAt = releaseAt
            if case .pcm(let pcm) = source { position = max(0, offset) * pcm.sampleRate }
        }

        var envelopeLevel: Double {
            if let release { return Envelope.releaseLevel(from: release.level, elapsed: release.elapsed, duration: release.duration) }
            return envelope.level(held: held)
        }
    }

    struct Group: Sendable {
        var parent: Int?
        var gain: Double
        var paused: Bool
    }

    let outputRate: Double
    private(set) var voices: [Voice] = []
    private(set) var groups: [Int: Group] = [:]
    /// Voices that finished since the last `takeEnded`.
    private var ended: [UInt64] = []
    /// The last `render`'s output, reused to avoid allocating on the audio thread.
    private(set) var output: [Float] = []

    init(outputRate: Double) {
        self.outputRate = outputRate
    }

    // MARK: Changes from the main actor

    mutating func setGroup(_ id: Int, parent: Int?, gain: Double, paused: Bool) {
        groups[id] = Group(parent: parent, gain: gain, paused: paused)
    }

    mutating func start(_ voice: Voice) {
        voices.append(voice)
    }

    mutating func update(_ id: UInt64, volume: Double, pan: Double, rate: Double, loops: Bool) {
        modify(id) { $0.volume = volume; $0.pan = pan; $0.rate = rate; $0.loops = loops }
    }

    mutating func setPaused(_ id: UInt64, _ paused: Bool) {
        modify(id) { $0.paused = paused }
    }

    /// Lets go of the note: fades from where the envelope is to silence over `fade` seconds.
    mutating func release(_ id: UInt64, fade: Double) {
        modify(id) { voice in
            let duration = max(fade, Envelope.minimumFade)
            if let release = voice.release, release.duration - release.elapsed <= duration { return }  // already ending sooner
            voice.release = (voice.envelopeLevel, 0, duration)
        }
    }

    mutating func seek(_ id: UInt64, to seconds: Double) {
        modify(id) { voice in
            guard case .pcm(let pcm) = voice.source else { return }
            let frames = Double(pcm.frames)
            var position = max(0, seconds) * pcm.sampleRate
            if voice.loops, frames > 0 { position = position.truncatingRemainder(dividingBy: frames) }
            voice.position = min(position, frames)
        }
    }

    /// Seconds into the sound (a tone: seconds played), or nil if the voice has ended.
    func position(_ id: UInt64) -> Double? {
        guard let voice = voices.first(where: { $0.id == id }) else { return nil }
        if case .pcm(let pcm) = voice.source { return voice.position / pcm.sampleRate }
        return voice.played
    }

    mutating func takeEnded() -> [UInt64] {
        defer { ended.removeAll(keepingCapacity: true) }
        return ended
    }

    private mutating func modify(_ id: UInt64, _ change: (inout Voice) -> Void) {
        if let i = voices.firstIndex(where: { $0.id == id }) { change(&voices[i]) }
    }

    // MARK: Rendering

    /// Mixes the next `frames` frames into `output` (interleaved stereo).
    mutating func render(frames: Int) {
        if output.count != frames * 2 {
            output = [Float](repeating: 0, count: frames * 2)
        } else {
            for i in output.indices { output[i] = 0 }
        }
        guard frames > 0 else { return }
        let effective = effectiveGroups()
        let outputRate = outputRate
        var finished: [Int] = []
        // Moved out (not copied) so they can be changed while the buffer is borrowed.
        var buffer = output, list = voices
        output = []; voices = []
        buffer.withUnsafeMutableBufferPointer { out in
            for v in list.indices {
                let group = effective[list[v].group] ?? (gain: 1, paused: false)
                if Self.renderVoice(&list[v], group: group, outputRate: outputRate, into: out, frames: frames) {
                    finished.append(v)
                }
            }
        }
        for v in finished.reversed() {
            ended.append(list[v].id)
            list.remove(at: v)
        }
        output = buffer
        voices = list
    }

    /// Each group's gain and pause after its parents'.
    private func effectiveGroups() -> [Int: (gain: Double, paused: Bool)] {
        var result: [Int: (gain: Double, paused: Bool)] = [:]
        func resolve(_ id: Int, depth: Int) -> (gain: Double, paused: Bool) {
            if let known = result[id] { return known }
            guard let group = groups[id] else { return (1, false) }
            var value = (gain: group.gain, paused: group.paused)
            if let parent = group.parent, depth < 32 {
                let p = resolve(parent, depth: depth + 1)
                value = (value.gain * p.gain, value.paused || p.paused)
            }
            result[id] = value
            return value
        }
        for id in groups.keys { _ = resolve(id, depth: 0) }
        return result
    }

    /// Adds one voice into `out`. Returns true when it has finished.
    private static func renderVoice(_ voice: inout Voice, group: (gain: Double, paused: Bool), outputRate: Double,
                             into out: UnsafeMutableBufferPointer<Float>, frames: Int) -> Bool {
        let zero = SIMD4<Float>(repeating: 0)
        let pausedNow = voice.paused || group.paused
        // Let go while paused (and already silent): it ends there. A voice already fading out
        // when its group pauses finishes its fade.
        if pausedNow && voice.release != nil && (voice.lastGains ?? zero) == zero { return true }
        let silent = pausedNow && voice.release == nil
        var channels = 1
        if case .pcm(let pcm) = voice.source { channels = pcm.channels }
        let target = silent ? zero : Self.gains(volume: voice.volume * group.gain, pan: voice.pan, channels: channels)
        let start = voice.lastGains ?? target  // a new voice starts at its level: no fade in
        voice.lastGains = target
        // Paused and already faded out: hold still. (Pausing fades over one block, then stops.)
        if silent && start == zero { return false }

        let dt = 1 / outputRate
        let step = Float(1) / Float(frames)
        var pcm: PCM?, tone: (waveform: Waveform, frequency: Double)?
        switch voice.source {
        case .pcm(let p): pcm = p
        case .tone(let w, let f): tone = (w, f)
        }
        let channels2 = pcm?.channels == 2
        let count = pcm?.frames ?? 0
        let advance = pcm.map { voice.rate * $0.sampleRate * dt } ?? 0

        return (pcm?.samples ?? []).withUnsafeBufferPointer { s in
            for i in 0..<frames {
                // Envelope: held, then (once let go) releasing to silence.
                let level: Double
                if let release = voice.release {
                    if release.elapsed >= release.duration { return true }
                    level = Envelope.releaseLevel(from: release.level, elapsed: release.elapsed, duration: release.duration)
                    voice.release!.elapsed += dt
                } else {
                    level = voice.envelope.level(held: voice.held)
                    voice.held += dt
                    if let at = voice.releaseAt, voice.held >= at {
                        voice.release = (voice.envelope.level(held: at), 0, max(voice.envelope.release, Envelope.minimumFade))
                    }
                }
                voice.played += dt

                // The source's sample(s) at the current position.
                var left: Float, right: Float = 0
                if let tone {
                    left = Self.wave(tone.waveform, phase: voice.position)
                    voice.position += tone.frequency * voice.rate * dt
                    voice.position -= voice.position.rounded(.down)
                } else {
                    let index = Int(voice.position)
                    if index >= count { return true }
                    let fraction = Float(voice.position - Double(index))
                    let next = index + 1 < count ? index + 1 : (voice.loops ? 0 : index)
                    if channels2 {
                        left = s[2 * index] + (s[2 * next] - s[2 * index]) * fraction
                        right = s[2 * index + 1] + (s[2 * next + 1] - s[2 * index + 1]) * fraction
                    } else {
                        left = s[index] + (s[next] - s[index]) * fraction
                    }
                    voice.position += advance
                    if voice.loops && voice.position >= Double(count) {
                        voice.position = voice.position.truncatingRemainder(dividingBy: Double(count))
                    }
                }

                let t = Float(i + 1) * step
                let g = start + (target - start) * t
                let e = Float(level)
                out[2 * i] += (g[0] * left + g[1] * right) * e
                out[2 * i + 1] += (g[2] * left + g[3] * right) * e
            }
            if let release = voice.release, release.elapsed >= release.duration { return true }
            return pcm != nil && !voice.loops && voice.position >= Double(count)
        }
    }

    /// The 2x2 matrix (as left←L, left←R, right←L, right←R) for `gain` and `pan`, following
    /// Web Audio's StereoPannerNode: equal-power panning for mono; for stereo, the side panned
    /// away from is folded into the other.
    static func gains(volume: Double, pan: Double, channels: Int) -> SIMD4<Float> {
        let p = min(max(pan, -1), 1)
        let g = Float(max(0, volume))
        if channels == 1 {
            let x = (p + 1) / 2 * Double.pi / 2
            return g * SIMD4(Float(cos(x)), 0, Float(sin(x)), 0)
        }
        if p <= 0 {
            let x = (p + 1) * Double.pi / 2
            return g * SIMD4(1, Float(cos(x)), 0, Float(sin(x)))
        }
        let x = p * Double.pi / 2
        return g * SIMD4(Float(cos(x)), 0, Float(sin(x)), 1)
    }

    /// One cycle of `waveform` at `phase` (0..<1), in -1...1, starting at 0 going up like a sine.
    static func wave(_ waveform: Waveform, phase: Double) -> Float {
        switch waveform {
        case .sine: Float(sin(2 * Double.pi * phase))
        case .square: phase < 0.5 ? 1 : -1
        case .sawtooth: Float(phase < 0.5 ? 2 * phase : 2 * phase - 2)
        case .triangle: Float(phase < 0.25 ? 4 * phase : (phase < 0.75 ? 2 - 4 * phase : 4 * phase - 4))
        }
    }
}
