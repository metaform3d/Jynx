#if canImport(CJynxAudio)
import CJynxAudio
#endif
import JynxCore
#if os(WASI)
import JavaScriptKit
#endif

/// Decoded audio: 32-bit float samples in -1...1, interleaved by channel (left, right, left...).
public struct PCM: Sendable, Equatable {
    public var samples: [Float]
    /// 1 (mono) or 2 (stereo).
    public var channels: Int
    /// Frames per second (a frame is one sample per channel).
    public var sampleRate: Double

    /// `channels` must be 1 or 2: more are mixed down to stereo (first two kept), as there's
    /// only a stereo output.
    public init(samples: [Float], channels: Int = 1, sampleRate: Double = 44_100) {
        precondition(channels >= 1, "PCM needs at least one channel")
        precondition(sampleRate > 0, "PCM needs a positive sample rate")
        if channels <= 2 {
            self.samples = samples
            self.channels = channels
        } else {
            let frames = samples.count / channels
            var stereo = [Float](repeating: 0, count: frames * 2)
            for f in 0..<frames {
                stereo[2 * f] = samples[f * channels]
                stereo[2 * f + 1] = samples[f * channels + 1]
            }
            self.samples = stereo
            self.channels = 2
        }
        self.sampleRate = sampleRate
    }

    public var frames: Int { samples.count / channels }
    public var duration: Double { Double(frames) / sampleRate }
}

/// Something to play: a decoded file (from `Assets.sound`) or samples made in code. Play it
/// with `context.audio.play(sound)` or a `SoundPlayer`. Any number of players can share one.
///
/// Formats: natively WAV (8/16/24/32-bit integer or 32-bit float) and Ogg Vorbis. In the
/// browser, whatever it decodes: WAV, MP3 and AAC everywhere, Ogg Vorbis in most browsers but
/// older Safari. WAV or Ogg Vorbis works on both.
@MainActor
public final class Sound {
    /// Natively, always; in the browser, only for a sound made from samples (decoded files stay
    /// in the browser's own buffer).
    public let pcm: PCM?
    public let duration: Double
    public let channels: Int
    public let sampleRate: Double
    /// For error messages and debugging: the file's name, or what made it.
    public let name: String

    #if os(WASI)
    /// The Web Audio buffer: decoded by the browser, or made from `pcm` when first played.
    var webBuffer: JSObject?

    init(webBuffer: JSObject, name: String) {
        self.webBuffer = webBuffer
        pcm = nil
        duration = webBuffer.duration.number ?? 0
        channels = Int(webBuffer.numberOfChannels.number ?? 1)
        sampleRate = webBuffer.sampleRate.number ?? 44_100
        self.name = name
    }
    #endif

    public init(_ pcm: PCM, name: String = "samples") {
        self.pcm = pcm
        duration = pcm.duration
        channels = pcm.channels
        sampleRate = pcm.sampleRate
        self.name = name
    }

    /// Samples made in code: `channels` (1 or 2) interleaved, in -1...1.
    public convenience init(samples: [Float], channels: Int = 1, sampleRate: Double = 44_100, name: String = "samples") {
        self.init(PCM(samples: samples, channels: channels, sampleRate: sampleRate), name: name)
    }

    /// Decodes a sound file's bytes (see the formats above). `Assets.sound` loads and decodes.
    public static func decode(_ bytes: [UInt8], name: String = "sound") async throws(SoundError) -> Sound {
        #if os(WASI)
        guard let web = Audio.shared.backend as? WebAudio else { throw .unsupportedFormat("this browser has no Web Audio") }
        return try await web.decode(bytes, name: name)
        #else
        return Sound(try decodePCM(bytes), name: name)
        #endif
    }

    /// White noise, `duration` seconds of it: loop it (`loops: true`) for as long as needed, and
    /// shape it with an `Envelope` for drums, wind or explosions.
    public static func noise(duration: Double = 1, sampleRate: Double = 44_100) -> Sound {
        var random = SystemRandomNumberGenerator()
        let count = max(1, Int(duration * sampleRate))
        let samples = (0..<count).map { _ in Float.random(in: -1...1, using: &random) }
        return Sound(samples: samples, sampleRate: sampleRate, name: "noise")
    }
}

/// A continuous wave at a pitch: the classic synthesizer sounds. Play one with an `Envelope`
/// to shape it into notes: `audio.play(Tone(.square, frequency: 440), for: 0.2, envelope: ...)`.
/// It sounds until stopped. `SoundPlayer.rate` bends its pitch.
public struct Tone: Sendable, Equatable {
    public var waveform: Waveform
    /// In Hz (cycles a second): 440 is the A above middle C.
    public var frequency: Double

    public init(_ waveform: Waveform = .sine, frequency: Double) {
        self.waveform = waveform
        self.frequency = frequency
    }

    /// The equal-tempered note `semitones` from the A above middle C (A4, 440 Hz):
    /// `Tone(.triangle, note: 3)` is C5, `note: -9` is middle C.
    public init(_ waveform: Waveform = .sine, note semitones: Double) {
        self.init(waveform, frequency: 440 * exp2(semitones / 12))
    }
}

public enum Waveform: Sendable, Equatable {
    /// Pure and soft.
    case sine
    /// Hollow and buzzy (the chiptune lead).
    case square
    /// Bright and harsh.
    case sawtooth
    /// Between sine and square: soft but clear.
    case triangle
}

public enum SoundError: Error, CustomStringConvertible {
    /// Not a format that can be decoded here.
    case unsupportedFormat(String)
    /// The right format, but damaged or using a feature that isn't supported.
    case invalid(String)

    public var description: String {
        switch self {
        case .unsupportedFormat(let detail): "unsupported sound format: \(detail)"
        case .invalid(let detail): "can't decode the sound: \(detail)"
        }
    }
}

/// Decodes WAV or (natively) Ogg Vorbis bytes.
public func decodePCM(_ bytes: [UInt8]) throws(SoundError) -> PCM {
    if bytes.starts(with: Array("RIFF".utf8)) { return try decodeWAV(bytes) }
    if bytes.starts(with: Array("OggS".utf8)) {
        #if canImport(CJynxAudio)
        return try decodeVorbis(bytes)
        #else
        throw .unsupportedFormat("Ogg Vorbis isn't decoded here")
        #endif
    }
    if bytes.starts(with: Array("ID3".utf8)) || (bytes.count > 1 && bytes[0] == 0xFF && bytes[1] & 0xE0 == 0xE0) {
        throw .unsupportedFormat("MP3 plays only in the browser: use WAV or Ogg Vorbis")
    }
    throw .unsupportedFormat("not WAV or Ogg Vorbis")
}

#if canImport(CJynxAudio)
private func decodeVorbis(_ bytes: [UInt8]) throws(SoundError) -> PCM {
    var channels: Int32 = 0, rate: Int32 = 0
    var output: UnsafeMutablePointer<Float>?
    let frames = bytes.withUnsafeBufferPointer {
        jynx_decode_vorbis($0.baseAddress, Int32($0.count), &channels, &rate, &output)
    }
    guard frames >= 0, let output, channels > 0, rate > 0 else { throw .invalid("not a readable Ogg Vorbis stream") }
    defer { jynx_audio_free(output) }
    let samples = Array(UnsafeBufferPointer(start: output, count: Int(frames) * Int(channels)))
    return PCM(samples: samples, channels: Int(channels), sampleRate: Double(rate))
}
#endif

/// Decodes a RIFF WAVE file: PCM integer samples of 8, 16, 24 or 32 bits, or 32/64-bit float.
public func decodeWAV(_ bytes: [UInt8]) throws(SoundError) -> PCM {
    func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
    func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
    guard bytes.count >= 12, bytes[8..<12].elementsEqual("WAVE".utf8) else { throw .invalid("not a WAVE file") }

    var format: (code: Int, channels: Int, rate: Int, bits: Int)?
    var data: Range<Int>?
    var at = 12
    while at + 8 <= bytes.count {
        let id = bytes[at..<at + 4], size = u32(at + 4)
        let body = at + 8
        let end = min(body + size, bytes.count)  // a truncated last chunk: take what's there
        if id.elementsEqual("fmt ".utf8) {
            guard size >= 16, body + 16 <= bytes.count else { throw .invalid("short fmt chunk") }
            var code = u16(body)
            if code == 0xFFFE, size >= 40, body + 26 <= bytes.count { code = u16(body + 24) }  // WAVE_FORMAT_EXTENSIBLE
            format = (code, u16(body + 2), u32(body + 4), u16(body + 14))
        } else if id.elementsEqual("data".utf8) {
            data = body..<end
        }
        at = body + size + (size & 1)  // chunks are padded to even sizes
    }
    guard let format else { throw .invalid("no fmt chunk") }
    guard let data else { throw .invalid("no data chunk") }
    guard format.channels > 0, format.rate > 0 else { throw .invalid("no channels or sample rate") }

    let supported = format.code == 1 ? [8, 16, 24, 32].contains(format.bits) : format.code == 3 && [32, 64].contains(format.bits)
    guard supported else {
        throw .unsupportedFormat("WAV format \(format.code) with \(format.bits)-bit samples (only PCM and float)")
    }
    let width = format.bits / 8
    let count = data.count / width / format.channels * format.channels
    var samples = [Float](repeating: 0, count: count)
    switch (format.code, format.bits) {
    case (1, 8):
        for i in 0..<count { samples[i] = (Float(bytes[data.lowerBound + i]) - 128) / 128 }
    case (1, 16):
        for i in 0..<count { samples[i] = Float(Int16(truncatingIfNeeded: u16(data.lowerBound + 2 * i))) / 32768 }
    case (1, 24):
        for i in 0..<count {
            let b = data.lowerBound + 3 * i
            let value = Int32(bitPattern: UInt32(bytes[b]) << 8 | UInt32(bytes[b + 1]) << 16 | UInt32(bytes[b + 2]) << 24) >> 8
            samples[i] = Float(value) / 8_388_608
        }
    case (1, 32):
        for i in 0..<count { samples[i] = Float(Int32(truncatingIfNeeded: u32(data.lowerBound + 4 * i))) / 2_147_483_648 }
    case (3, 32):
        for i in 0..<count { samples[i] = Float(bitPattern: UInt32(u32(data.lowerBound + 4 * i))) }
    case (3, 64):
        for i in 0..<count {
            let b = data.lowerBound + 8 * i
            samples[i] = Float(Double(bitPattern: UInt64(u32(b)) | UInt64(u32(b + 4)) << 32))
        }
    default:
        throw .unsupportedFormat("WAV format \(format.code) with \(format.bits)-bit samples (only PCM and float)")
    }
    return PCM(samples: samples, channels: format.channels, sampleRate: Double(format.rate))
}
