// Browser sound output: Web Audio nodes. Each group is a GainNode feeding its parent's; each
// voice is a source (a buffer or an oscillator) -> envelope gain -> volume gain -> stereo
// panner -> its group. Envelopes are scheduled as AudioParam ramps.
#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit
import JynxCore

@MainActor
final class WebAudio: AudioBackend {
    let context: JSObject
    var voicesEnded: (@MainActor ([UInt64]) -> Void)?
    private var groups: [Int: (node: JSObject, parent: Int?, paused: Bool)] = [:]
    private var voices: [UInt64: WebVoice] = [:]
    private var listeners: [JSClosure] = []

    var isAvailable: Bool { true }

    init?() {
        guard let make = JSObject.global.AudioContext.function ?? JSObject.global.webkitAudioContext.function else {
            print("Jynx: no sound: this browser has no Web Audio")
            return nil
        }
        context = make.new()
        // Browsers start audio suspended until the person interacts with the page.
        for type in ["pointerdown", "keydown", "touchend", "click"] {
            let unlock = JSClosure { [context] _ in
                if context.state.string != "running" { _ = context.resume!() }
                return .undefined
            }
            listeners.append(unlock)
            let options = JSObject.global.Object.function!.new()
            options["capture"] = .boolean(true)
            options["passive"] = .boolean(true)
            _ = JSObject.global.addEventListener!(type, unlock, options)
        }
    }

    var now: Double { context.currentTime.number ?? 0 }

    // MARK: Groups

    func setGroup(_ id: Int, parent: Int?, gain: Double, paused: Bool) {
        if let existing = groups[id] {
            setSmoothly(existing.node.gain, gain)
            if existing.paused != paused {
                groups[id]!.paused = paused
                for voice in voices.values { applyPause(voice) }
            }
            return
        }
        let node = context.createGain!().object!
        node.gain.object!.value = .number(gain)
        let destination = parent.flatMap { groups[$0]?.node } ?? context.destination.object!
        _ = node.connect!(destination)
        groups[id] = (node, parent, paused)
    }

    private func groupPaused(_ id: Int) -> Bool {
        var current: Int? = id
        var depth = 0
        while let g = current, let group = groups[g], depth < 32 {
            if group.paused { return true }
            current = group.parent
            depth += 1
        }
        return false
    }

    // MARK: Voices

    func start(_ id: UInt64, source: AudioSource, group: Int, settings: VoiceSettings,
               envelope: Envelope, releaseAt: Double?, offset: Double) -> Bool {
        guard let output = groups[group]?.node else { return false }
        let buffer: JSObject?
        switch source {
        case .sound(let sound):
            guard let b = webBuffer(for: sound) else { return false }
            buffer = b
        case .tone:
            buffer = nil
        }
        let voice = WebVoice(id: id, source: source, buffer: buffer, group: group, settings: settings,
                             envelope: envelope, releaseAt: releaseAt, context: context)
        _ = voice.panner.connect!(output)
        voice.position = max(0, offset)
        voices[id] = voice
        voice.userPaused = false
        if groupPaused(group) {
            voice.paused = true  // starts when the group is unpaused
        } else {
            run(voice, fadeIn: false)
        }
        return true
    }

    func update(_ id: UInt64, _ settings: VoiceSettings) {
        guard let voice = voices[id] else { return }
        let old = voice.settings
        if voice.isRunning && settings.rate != old.rate { voice.reanchor(now) }  // position so far at the old rate
        voice.settings = settings
        setSmoothly(voice.volumeGain.gain, settings.volume)
        setSmoothly(voice.panner.pan, min(max(settings.pan, -1), 1))
        guard let node = voice.node else { return }
        switch voice.source {
        case .sound:
            _ = node.playbackRate.object!.setValueAtTime!(settings.rate, now)
            node.loop = .boolean(settings.loops)
        case .tone(let tone):
            _ = node.frequency.object!.setValueAtTime!(tone.frequency * settings.rate, now)
        }
    }

    func setPaused(_ id: UInt64, _ paused: Bool) {
        guard let voice = voices[id] else { return }
        voice.userPaused = paused
        applyPause(voice)
    }

    func release(_ id: UInt64, fade: Double) {
        guard let voice = voices[id] else { return }
        let duration = max(fade, Envelope.minimumFade)
        let t = now
        if !voice.isRunning {
            finish(voice)
            return
        }
        if let release = voice.release(at: t), release.duration - release.elapsed <= duration { return }  // ending sooner already
        let level = voice.envelopeLevel(at: t)
        voice.explicitRelease = (t, level, duration)
        let gain = voice.envelopeGain.gain.object!
        _ = gain.cancelScheduledValues!(t)
        _ = gain.setValueAtTime!(level, t)
        _ = gain.linearRampToValueAtTime!(0, t + duration)
        _ = voice.node?.stop!(t + duration)
    }

    func seek(_ id: UInt64, to seconds: Double) {
        guard let voice = voices[id], case .sound = voice.source else { return }
        if voice.isRunning {
            voice.reanchor(now)
            voice.position = voice.wrapped(max(0, seconds))
            voice.generation += 1
            _ = voice.node?.stop!()
            voice.node = makeNode(voice, at: now)
        } else {
            voice.position = voice.wrapped(max(0, seconds))
        }
    }

    func position(_ id: UInt64) -> Double? {
        voices[id]?.position(at: now)
    }

    /// Pauses or resumes `voice` to match its own and its groups' pause. A voice fading out
    /// isn't held: it finishes.
    private func applyPause(_ voice: WebVoice) {
        let t = now
        let wanted = voice.userPaused || groupPaused(voice.group)
        guard wanted != voice.paused, voice.release(at: t) == nil else { return }
        if wanted {
            voice.reanchor(t)
            voice.paused = true
            // A short fade instead of a cut, so it doesn't click.
            let gain = voice.envelopeGain.gain.object!
            _ = gain.cancelScheduledValues!(t)
            _ = gain.setValueAtTime!(voice.envelopeLevel(at: t), t)
            _ = gain.linearRampToValueAtTime!(0, t + Envelope.minimumFade)
            voice.generation += 1
            _ = voice.node?.stop!(t + Envelope.minimumFade)
            voice.node = nil
        } else {
            voice.paused = false
            run(voice, fadeIn: true)
        }
    }

    /// Starts `voice`'s source from where it is, with its envelope scheduled from there.
    private func run(_ voice: WebVoice, fadeIn: Bool) {
        let t = now
        voice.anchor = t
        let lead = fadeIn ? Envelope.minimumFade : 0
        let (start, points) = voice.envelope.ramps(held: voice.held, releaseAt: voice.releaseAt)
        let gain = voice.envelopeGain.gain.object!
        _ = gain.cancelScheduledValues!(t)
        if fadeIn {
            _ = gain.setValueAtTime!(0, t)
            _ = gain.linearRampToValueAtTime!(start, t + lead)
        } else {
            _ = gain.setValueAtTime!(start, t)
        }
        for point in points { _ = gain.linearRampToValueAtTime!(point.level, t + lead + point.time) }
        voice.anchor = t + lead  // the envelope (and position) resume after the lead-in
        let node = makeNode(voice, at: t)
        if voice.releaseAt != nil, let end = points.last?.time { _ = node.stop!(t + lead + end) }
        voice.node = node
    }

    /// A new source node for `voice`, started now at its position.
    private func makeNode(_ voice: WebVoice, at t: Double) -> JSObject {
        let node: JSObject
        switch voice.source {
        case .sound:
            node = context.createBufferSource!().object!
            node.buffer = .object(voice.buffer!)
            node.loop = .boolean(voice.settings.loops)
            node.playbackRate.object!.value = .number(voice.settings.rate)
            _ = node.connect!(voice.envelopeGain)
            _ = node.start!(t, voice.position)
        case .tone(let tone):
            node = context.createOscillator!().object!
            node.type = .string(Self.oscillatorType(tone.waveform))
            node.frequency.object!.value = .number(tone.frequency * voice.settings.rate)
            _ = node.connect!(voice.envelopeGain)
            _ = node.start!(t)
        }
        let generation = voice.generation
        node.onended = .object(JSOneshotClosure { [weak self, weak voice] _ in
            MainActor.assumeIsolated {
                if let self, let voice, voice.generation == generation { self.finish(voice) }
            }
            return .undefined
        })
        return node
    }

    private func finish(_ voice: WebVoice) {
        guard voices.removeValue(forKey: voice.id) != nil else { return }
        voice.generation += 1
        _ = voice.node?.stop!()
        _ = voice.panner.disconnect!()
        voicesEnded?([voice.id])
    }

    private func setSmoothly(_ param: JSValue, _ value: Double) {
        _ = param.object!.setTargetAtTime!(value, now, 0.01)
    }

    private static func oscillatorType(_ waveform: Waveform) -> String {
        switch waveform {
        case .sine: "sine"
        case .square: "square"
        case .sawtooth: "sawtooth"
        case .triangle: "triangle"
        }
    }

    // MARK: Buffers

    /// The browser's buffer for `sound`, made from its samples the first time.
    private func webBuffer(for sound: Sound) -> JSObject? {
        if let buffer = sound.webBuffer { return buffer }
        guard let pcm = sound.pcm, pcm.frames > 0 else { return nil }
        let buffer = context.createBuffer!(pcm.channels, pcm.frames, pcm.sampleRate).object!
        for channel in 0..<pcm.channels {
            var samples = [Float](repeating: 0, count: pcm.frames)
            for f in 0..<pcm.frames { samples[f] = pcm.samples[f * pcm.channels + channel] }
            _ = buffer.copyToChannel!(JSTypedArray<Float32>(samples).jsValue, channel)
        }
        sound.webBuffer = buffer
        return buffer
    }

    func decode(_ bytes: [UInt8], name: String) async throws(SoundError) -> Sound {
        let array = JSTypedArray<UInt8>(bytes)
        do {
            let decoded = try await awaitAudioPromise(context.decodeAudioData!(array.jsObject.buffer))
            guard let buffer = decoded.object else { throw SoundError.invalid("the browser returned no audio") }
            return Sound(webBuffer: buffer, name: name)
        } catch let error as SoundError {
            throw error
        } catch let error as JSException {
            throw .unsupportedFormat("the browser couldn't decode \(name): \(error.thrownValue)")
        } catch {
            throw .invalid("\(error)")
        }
    }
}

/// One playing sound's nodes and where it's up to. Times are the AudioContext's seconds.
@MainActor
final class WebVoice {
    let id: UInt64
    let source: AudioSource
    let buffer: JSObject?
    let group: Int
    var settings: VoiceSettings
    let envelope: Envelope
    let releaseAt: Double?
    let envelopeGain: JSObject
    let volumeGain: JSObject
    let panner: JSObject
    /// The running source node: nil while paused.
    var node: JSObject?
    /// Bumped whenever `node` is replaced on purpose, so the old one's `ended` is ignored.
    var generation = 0
    var userPaused = false
    var paused = false

    /// At `anchor` (context time), the voice was `held` seconds into its note and `position`
    /// seconds into its sound (for a tone, seconds played).
    var anchor = 0.0
    var held = 0.0
    var position = 0.0
    /// Set by `release`: when, from what level, and over how long.
    var explicitRelease: (time: Double, level: Double, duration: Double)?

    var isRunning: Bool { !paused }

    init(id: UInt64, source: AudioSource, buffer: JSObject?, group: Int, settings: VoiceSettings,
         envelope: Envelope, releaseAt: Double?, context: JSObject) {
        self.id = id; self.source = source; self.buffer = buffer; self.group = group
        self.settings = settings; self.envelope = envelope; self.releaseAt = releaseAt
        envelopeGain = context.createGain!().object!
        volumeGain = context.createGain!().object!
        volumeGain.gain.object!.value = .number(settings.volume)
        panner = (context.createStereoPanner?().object) ?? context.createGain!().object!  // old Safari: no panning
        panner.pan.object?.value = .number(min(max(settings.pan, -1), 1))
        _ = envelopeGain.connect!(volumeGain)
        _ = volumeGain.connect!(panner)
    }

    private var duration: Double { buffer?.duration.number ?? 0 }

    func wrapped(_ seconds: Double) -> Double {
        guard case .sound = source, duration > 0 else { return seconds }
        return settings.loops ? seconds.truncatingRemainder(dividingBy: duration) : min(seconds, duration)
    }

    func heldTime(at t: Double) -> Double { paused ? held : held + max(0, t - anchor) }

    func position(at t: Double) -> Double {
        guard !paused else { return position }
        let elapsed = max(0, t - anchor)
        if case .sound = source { return wrapped(position + elapsed * settings.rate) }
        return position + elapsed
    }

    /// Moves the anchor to `t`, keeping held time and position.
    func reanchor(_ t: Double) {
        held = heldTime(at: t)
        position = position(at: t)
        anchor = t
    }

    /// The release in progress at `t`, if any: explicit, or from `releaseAt`.
    func release(at t: Double) -> (level: Double, elapsed: Double, duration: Double)? {
        if let r = explicitRelease { return (r.level, t - r.time, r.duration) }
        if let at = releaseAt {
            let h = heldTime(at: t)
            if h >= at { return (envelope.level(held: at), h - at, max(envelope.release, Envelope.minimumFade)) }
        }
        return nil
    }

    func envelopeLevel(at t: Double) -> Double {
        if let r = release(at: t) { return Envelope.releaseLevel(from: r.level, elapsed: r.elapsed, duration: r.duration) }
        return envelope.level(held: heldTime(at: t))
    }
}

/// Waits for a JS promise. (JynxGPU's helper is package-internal to it.)
private func awaitAudioPromise(_ value: JSValue) async throws -> JSValue {
    guard let promise = value.object.flatMap(JSPromise.init) else { return value }
    return try await resolve(Unchecked(value: promise)).value
}

/// Browser WebAssembly runs on the page's single thread, so these values can't race.
private struct Unchecked<T>: @unchecked Sendable { let value: T }

private func resolve(_ promise: Unchecked<JSPromise>) async throws -> Unchecked<JSValue> {
    Unchecked(value: try await promise.value.value)
}
#endif
