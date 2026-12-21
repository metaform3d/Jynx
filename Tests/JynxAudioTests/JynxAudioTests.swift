import Testing
@testable import JynxAudio
import JynxCore

@Suite struct EnvelopeTests {
    let adsr = Envelope(attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.4)

    @Test func levelsFollowTheStages() {
        #expect(adsr.level(held: 0) == 0)
        #expect(abs(adsr.level(held: 0.05) - 0.5) < 1e-12)   // halfway up the attack
        #expect(abs(adsr.level(held: 0.1) - 1) < 1e-12)      // peak
        #expect(abs(adsr.level(held: 0.2) - 0.75) < 1e-12)   // halfway down the decay
        #expect(adsr.level(held: 0.3) == 0.5)
        #expect(adsr.level(held: 10) == 0.5)                 // sustained
        #expect(Envelope.none.level(held: 0) == 1)
    }

    @Test func releaseFallsFromWhereverItIs() {
        #expect(Envelope.releaseLevel(from: 0.8, elapsed: 0, duration: 0.4) == 0.8)
        #expect(abs(Envelope.releaseLevel(from: 0.8, elapsed: 0.2, duration: 0.4) - 0.4) < 1e-12)
        #expect(Envelope.releaseLevel(from: 0.8, elapsed: 0.5, duration: 0.4) == 0)
    }

    @Test func valuesAreClamped() {
        let e = Envelope(attack: -1, sustain: 2)
        #expect(e.attack == 0 && e.sustain == 1)
    }

    @Test func rampsFromTheStart() {
        let (start, points) = adsr.ramps(held: 0)
        #expect(start == 0)
        #expect(points.map(\.time) == [0.1, 0.30000000000000004] || points.map(\.time) == [0.1, 0.3])
        #expect(points.map(\.level) == [1, 0.5])
    }

    @Test func rampsFromPartWayAndWithARelease() {
        // Resumed in the decay, let go at 0.5 s held.
        let (start, points) = adsr.ramps(held: 0.2, releaseAt: 0.5)
        #expect(abs(start - 0.75) < 1e-12)
        #expect(points.count == 3)
        #expect(abs(points[0].time - 0.1) < 1e-12 && points[0].level == 0.5)  // decay ends
        #expect(abs(points[1].time - 0.3) < 1e-12 && points[1].level == 0.5)  // let go
        #expect(abs(points[2].time - 0.7) < 1e-12 && points[2].level == 0)    // silent
    }

    @Test func rampsCutShortByAnEarlyRelease() {
        // Let go halfway up the attack: no peak, straight down from 0.5.
        let (start, points) = adsr.ramps(held: 0, releaseAt: 0.05)
        #expect(start == 0)
        #expect(points.count == 2)
        #expect(abs(points[0].level - 0.5) < 1e-12 && abs(points[0].time - 0.05) < 1e-12)
        #expect(points[1].level == 0 && abs(points[1].time - 0.45) < 1e-12)
    }
}

@Suite struct DecodingTests {
    /// A WAV file around `data`.
    func wav(format: Int, channels: Int, rate: Int, bits: Int, data: [UInt8], extra: [UInt8] = []) -> [UInt8] {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16(v >> 16) }
        let block = channels * bits / 8
        let fmt = le16(format) + le16(channels) + le32(rate) + le32(rate * block) + le16(block) + le16(bits)
        var body = Array("WAVE".utf8) + Array("fmt ".utf8) + le32(fmt.count) + fmt + extra
        body += Array("data".utf8) + le32(data.count) + data
        if data.count % 2 == 1 { body.append(0) }
        return Array("RIFF".utf8) + le32(body.count) + body
    }

    @Test func sixteenBitMono() throws {
        let bytes = wav(format: 1, channels: 1, rate: 8000, bits: 16, data: [0x00, 0x40, 0x00, 0xC0, 0xFF, 0x7F])
        let pcm = try decodePCM(bytes)
        #expect(pcm.channels == 1 && pcm.sampleRate == 8000 && pcm.frames == 3)
        #expect(pcm.samples[0] == 0.5 && pcm.samples[1] == -0.5)
        #expect(abs(pcm.samples[2] - 1) < 1e-4)
    }

    @Test func eightBitStereoWithAnOddLengthChunkBefore() throws {
        // An unknown odd-sized chunk (padded to even) before data must be skipped.
        let list = Array("LIST".utf8) + [3, 0, 0, 0, 1, 2, 3, 0]
        let bytes = wav(format: 1, channels: 2, rate: 11025, bits: 8, data: [128, 255, 0, 128], extra: list)
        let pcm = try decodePCM(bytes)
        #expect(pcm.channels == 2 && pcm.frames == 2)
        #expect(pcm.samples == [0, 127.0 / 128, -1, 0])
    }

    @Test func twentyFourBitAndFloat() throws {
        let pcm24 = try decodePCM(wav(format: 1, channels: 1, rate: 48000, bits: 24, data: [0, 0, 0xC0, 0, 0, 0x40]))
        #expect(pcm24.samples == [-0.5, 0.5])
        let half = Float(0.25).bitPattern
        let data = (0..<4).map { UInt8(half >> (8 * $0) & 0xFF) }
        let pcmF = try decodePCM(wav(format: 3, channels: 1, rate: 44100, bits: 32, data: data))
        #expect(pcmF.samples == [0.25])
    }

    @Test func moreThanTwoChannelsKeepTheFirstTwo() {
        let pcm = PCM(samples: [1, 2, 3, 4, 5, 6], channels: 3)
        #expect(pcm.channels == 2 && pcm.samples == [1, 2, 4, 5])
    }

    @Test func rejectsWhatItCantRead() {
        #expect(throws: SoundError.self) { try decodePCM(Array("hello".utf8)) }
        #expect(throws: SoundError.self) { try decodePCM([0xFF, 0xFB, 0x90, 0x00]) }  // MP3 frame
        #expect(throws: SoundError.self) {
            try decodePCM(wav(format: 2, channels: 1, rate: 8000, bits: 4, data: [0, 0]))  // ADPCM
        }
    }

    @Test func oggVorbis() throws {
        let path = String(#filePath.prefix(upTo: #filePath.lastIndex(of: "/")!)) + "/Fixtures/a440-stereo.ogg"
        let bytes = try #require(readFile(path))
        let pcm = try decodePCM(bytes)
        #expect(pcm.channels == 2 && pcm.sampleRate == 22050)
        #expect(abs(pcm.duration - 0.25) < 0.01)
        // A sine of amplitude 1/8 (ffmpeg's default): RMS about 0.088.
        let rms = (pcm.samples.reduce(0) { $0 + $1 * $1 } / Float(pcm.samples.count)).squareRoot()
        #expect(rms > 0.06 && rms < 0.12)
    }

    func readFile(_ path: String) -> [UInt8]? {
        guard let file = fopen(path, "rb") else { return nil }
        defer { fclose(file) }
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = fread(&buffer, 1, buffer.count, file)
            if n <= 0 { break }
            bytes += buffer[0..<n]
        }
        return bytes
    }

    @Test func notes() {
        #expect(Tone(note: 0).frequency == 440)
        #expect(abs(Tone(note: 12).frequency - 880) < 1e-9)
        #expect(abs(Tone(note: -9).frequency - 261.6255653) < 1e-6)  // middle C
    }
}

@Suite struct MixerTests {
    /// A power of two, so time steps are exact and envelope stages end on whole samples.
    static let rate = 1024.0
    static let dt = 1 / rate

    func mixer() -> Mixer {
        var m = Mixer(outputRate: Self.rate)
        m.setGroup(0, parent: nil, gain: 1, paused: false)
        m.setGroup(1, parent: 0, gain: 1, paused: false)
        return m
    }

    func voice(_ source: Mixer.Source, id: UInt64 = 1, group: Int = 1, volume: Double = 1, pan: Double = 0,
               rate: Double = 1, loops: Bool = false, envelope: Envelope = .none, releaseAt: Double? = nil) -> Mixer.Voice {
        Mixer.Voice(id: id, source: source, group: group, volume: volume, pan: pan, rate: rate, loops: loops,
                    envelope: envelope, releaseAt: releaseAt, offset: 0)
    }

    /// A constant stereo PCM of `frames` frames at the mixer's rate.
    func dc(_ frames: Int, left: Float = 1, right: Float = 1) -> Mixer.Source {
        .pcm(PCM(samples: (0..<frames).flatMap { _ in [left, right] }, channels: 2, sampleRate: Self.rate))
    }

    func lefts(_ m: Mixer) -> [Float] { stride(from: 0, to: m.output.count, by: 2).map { m.output[$0] } }
    func rights(_ m: Mixer) -> [Float] { stride(from: 1, to: m.output.count, by: 2).map { m.output[$0] } }

    @Test func playsASoundToItsEndAndReportsIt() {
        var m = mixer()
        m.start(voice(dc(10)))
        m.render(frames: 8)
        #expect(lefts(m) == Array(repeating: 1, count: 8))
        #expect(m.takeEnded().isEmpty)
        m.render(frames: 8)
        #expect(lefts(m) == [1, 1, 0, 0, 0, 0, 0, 0])
        #expect(m.takeEnded() == [1])
        #expect(m.voices.isEmpty)
    }

    @Test func loopsWrapAround() {
        var m = mixer()
        let ramp = PCM(samples: [0, 0.25, 0.5, 0.75], channels: 1, sampleRate: Self.rate)
        m.start(voice(.pcm(ramp), pan: -1, loops: true))  // mono hard left: gain 1 on the left
        m.render(frames: 6)
        let l = lefts(m)
        #expect(zip(l, [0, 0.25, 0.5, 0.75, 0, 0.25] as [Float]).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(m.takeEnded().isEmpty)
    }

    @Test func rateResamples() {
        var m = mixer()
        let ramp = PCM(samples: [0, 1, 2, 3, 4, 5, 6, 7], channels: 1, sampleRate: Self.rate)
        m.start(voice(.pcm(ramp), pan: -1, rate: 0.5))
        m.render(frames: 4)
        #expect(zip(lefts(m), [0, 0.5, 1, 1.5] as [Float]).allSatisfy { abs($0 - $1) < 1e-6 })
        // Twice the rate: 8 frames of source are used up in 4.
        var fast = mixer()
        fast.start(voice(.pcm(ramp), pan: -1, rate: 2))
        fast.render(frames: 5)
        #expect(lefts(fast) == [0, 2, 4, 6, 0])
        #expect(fast.takeEnded() == [1])
    }

    @Test func monoPansWithEqualPower() {
        let centre = Mixer.gains(volume: 1, pan: 0, channels: 1)
        #expect(abs(centre[0] - 0.70710677) < 1e-6 && abs(centre[2] - 0.70710677) < 1e-6)
        let right = Mixer.gains(volume: 1, pan: 1, channels: 1)
        #expect(abs(right[0]) < 1e-6 && right[2] == 1)
    }

    @Test func stereoPanFoldsTheFarSideIn() {
        #expect(Mixer.gains(volume: 1, pan: 0, channels: 2).x == 1)
        let g = Mixer.gains(volume: 1, pan: -1, channels: 2)  // all to the left
        #expect(g[0] == 1 && abs(g[1] - 1) < 1e-6 && g[2] == 0 && abs(g[3]) < 1e-6)
        var m = mixer()
        m.start(voice(dc(10, left: 0.25, right: 0.5), pan: -1))
        m.render(frames: 2)
        #expect(lefts(m) == [0.75, 0.75])
        #expect(rights(m).allSatisfy { abs($0) < 1e-6 })
    }

    @Test func groupsMultiplyAndSmoothChanges() {
        var m = mixer()
        m.setGroup(1, parent: 0, gain: 0.5, paused: false)
        m.setGroup(0, parent: nil, gain: 0.5, paused: false)
        m.start(voice(dc(100), volume: 2))
        m.render(frames: 4)
        #expect(lefts(m) == [0.5, 0.5, 0.5, 0.5])  // starts at its level: no fade in
        m.setGroup(1, parent: 0, gain: 1, paused: false)
        m.render(frames: 4)
        #expect(lefts(m) == [0.625, 0.75, 0.875, 1])  // ramps to the new level over the block
    }

    @Test func groupPauseHoldsPositionAndFadesOut() {
        var m = mixer()
        let ramp = PCM(samples: (0..<100).map { Float($0) }, channels: 1, sampleRate: Self.rate)
        m.start(voice(.pcm(ramp), pan: -1))
        m.render(frames: 4)
        m.setGroup(0, parent: nil, gain: 1, paused: true)  // the master pauses everything
        m.render(frames: 4)  // fades out over this block, still advancing
        #expect(lefts(m) == [4 * 0.75, 5 * 0.5, 6 * 0.25, 0])
        let held = m.position(1)
        m.render(frames: 4)
        #expect(lefts(m) == [0, 0, 0, 0])
        #expect(m.position(1) == held)
        m.setGroup(0, parent: nil, gain: 1, paused: false)
        m.render(frames: 2)
        #expect(lefts(m) == [8 * 0.5, 9])  // fades back in from where it was
    }

    @Test func envelopeShapesATone() {
        var m = mixer()
        // (Releases are at least Envelope.minimumFade, about 5 samples here: this one is 8.)
        let env = Envelope(attack: 4 * Self.dt, decay: 4 * Self.dt, sustain: 0.5, release: 8 * Self.dt)
        // A square wave at 1/8 the output rate, hard left, so samples are ±level.
        m.start(voice(.tone(.square, frequency: Self.rate / 8), pan: -1, envelope: env, releaseAt: 10 * Self.dt))
        m.render(frames: 20)
        let levels = lefts(m).map(abs)
        let expected: [Float] = [0, 0.25, 0.5, 0.75, 1, 0.875, 0.75, 0.625, 0.5, 0.5,             // attack, decay, sustain
                                 0.5, 0.4375, 0.375, 0.3125, 0.25, 0.1875, 0.125, 0.0625, 0, 0]  // let go after 10
        #expect(zip(levels, expected).allSatisfy { abs($0 - $1) < 1e-6 }, "\(levels)")
        #expect(m.takeEnded() == [1])
    }

    @Test func releaseFadesFromTheCurrentLevelAndEnds() {
        var m = mixer()
        m.start(voice(dc(1000), pan: 0))
        m.render(frames: 2)
        m.release(1, fade: 8 * Self.dt)
        m.render(frames: 10)
        #expect(lefts(m) == [1, 0.875, 0.75, 0.625, 0.5, 0.375, 0.25, 0.125, 0, 0])
        #expect(m.takeEnded() == [1])
    }

    @Test func releasingAPausedVoiceEndsIt() {
        var m = mixer()
        m.start(voice(dc(1000)))
        m.render(frames: 2)
        m.setPaused(1, true)
        m.render(frames: 2)
        m.release(1, fade: 1)
        m.render(frames: 2)
        #expect(m.takeEnded() == [1])
    }

    @Test func seekAndPosition() {
        var m = mixer()
        m.start(voice(dc(1024), loops: true))
        m.render(frames: 256)
        #expect(m.position(1) == 0.25)
        m.seek(1, to: 1.5)  // past the end of a loop: wraps
        #expect(m.position(1) == 0.5)
        #expect(m.position(99) == nil)
    }
}

@Suite @MainActor struct GroupTests {
    @Test func effectiveVolumeAndNesting() {
        let audio = Audio.shared
        let steps = audio.makeGroup("footsteps", in: audio.effects)
        #expect(steps.isInside(.effects) && steps.isInside(.master) && !steps.isInside(.music))
        steps.volume = 0.5
        audio.effects.volume = 0.5
        #expect(steps.effectiveVolume == 0.25)
        audio.master.isMuted = true
        #expect(steps.effectiveVolume == 0)
        audio.master.isMuted = false
        audio.effects.volume = 1
    }
}
