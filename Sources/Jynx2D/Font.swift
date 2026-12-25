import CJynxText
import JynxCore

/// A TrueType/OpenType (glyf outlines) font, read with stb_truetype.
///
/// Text is laid out left to right, one Unicode scalar per glyph, with kerning: enough for
/// Latin, Greek, Cyrillic and similar scripts. No complex shaping (Arabic, Indic...) or
/// fallback fonts yet. `Font.default` is a subset of Noto Sans: Latin, Latin-1, Latin
/// Extended-A and common punctuation; other characters draw as a box.
public final class Font: @unchecked Sendable {  // immutable after init; stb only reads it
    private let info: UnsafeMutablePointer<stbtt_fontinfo>
    private let data: UnsafeMutableRawPointer?  // owned copy of the font file, if any
    /// The font file. It lives as long as the font.
    public let file: UnsafeBufferPointer<UInt8>
    /// Vertical metrics in font units (ascent up from the baseline, descent down: negative).
    let ascent, descent, lineGap: Int32
    let unitsPerEm: Float
    /// Glyph indices for ASCII, looked up once.
    private var asciiGlyphs = [Int32](repeating: 0, count: 128)

    /// Loads a font from the bytes of a .ttf/.otf file. Nil if the data isn't a usable font.
    public convenience init?(data bytes: [UInt8], index: Int = 0) {
        let copy = UnsafeMutableRawPointer.allocate(byteCount: max(bytes.count, 1), alignment: 4)
        bytes.withUnsafeBytes { copy.copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
        self.init(bytes: UnsafePointer(copy.assumingMemoryBound(to: UInt8.self)), count: bytes.count, owned: copy, index: index)
    }

    private init?(bytes: UnsafePointer<UInt8>, count: Int, owned: UnsafeMutableRawPointer?, index: Int) {
        info = .allocate(capacity: 1)
        data = owned
        file = UnsafeBufferPointer(start: bytes, count: count)
        let offset = stbtt_GetFontOffsetForIndex(bytes, Int32(index))
        guard offset >= 0, stbtt_InitFont(info, bytes, offset) != 0 else {
            info.deallocate()
            owned?.deallocate()
            return nil
        }
        var a: Int32 = 0, d: Int32 = 0, g: Int32 = 0
        stbtt_GetFontVMetrics(info, &a, &d, &g)
        ascent = a; descent = d; lineGap = g
        // ScaleForMappingEmToPixels(1) is 1 / unitsPerEm.
        unitsPerEm = 1 / stbtt_ScaleForMappingEmToPixels(info, 1)
        for c in 0..<128 { asciiGlyphs[c] = stbtt_FindGlyphIndex(info, Int32(c)) }
    }

    deinit {
        info.deallocate()
        data?.deallocate()
    }

    /// Jynx's built-in font (Noto Sans Regular, subset; SIL Open Font License 1.1).
    public static let `default`: Font = Font(bytes: jynx_default_font_data(), count: Int(jynx_default_font_size), owned: nil, index: 0)!

    // MARK: Metrics

    /// Vertical measurements for text of `size` pixels (the em size, as in CSS `font-size`).
    public func metrics(size: Double) -> FontMetrics {
        let s = size / Double(unitsPerEm)
        return FontMetrics(ascent: Double(ascent) * s, descent: Double(-descent) * s,
                           lineHeight: Double(ascent - descent + lineGap) * s)
    }

    /// Width of the widest line of `text` at `size` pixels.
    public func width(of text: String, size: Double) -> Double {
        var widest = 0.0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            widest = max(widest, lineWidth(line.unicodeScalars, size: size))
        }
        return widest
    }

    func lineWidth(_ scalars: Substring.UnicodeScalarView, size: Double) -> Double {
        var pen: Int32 = 0
        var previous: Int32 = -1
        for scalar in scalars {
            let g = glyph(for: scalar)
            if previous >= 0 { pen += kerning(previous, g) }
            pen += advance(g)
            previous = g
        }
        return Double(pen) * size / Double(unitsPerEm)
    }

    // MARK: Glyphs (used by Canvas)

    @inline(__always) func glyph(for scalar: Unicode.Scalar) -> Int32 {
        scalar.value < 128 ? asciiGlyphs[Int(scalar.value)] : stbtt_FindGlyphIndex(info, Int32(bitPattern: scalar.value))
    }

    /// Horizontal advance in font units.
    func advance(_ glyph: Int32) -> Int32 {
        var advance: Int32 = 0, bearing: Int32 = 0
        stbtt_GetGlyphHMetrics(info, glyph, &advance, &bearing)
        return advance
    }

    func kerning(_ a: Int32, _ b: Int32) -> Int32 {
        stbtt_GetGlyphKernAdvance(info, a, b)
    }

    /// Renders `glyph` at `pixelSize` (em), shifted right by `shiftX` (0..<1) pixels.
    /// Returns the bitmap's offset from the pen position (y down) and 8-bit coverage, row by row.
    func rasterize(_ glyph: Int32, pixelSize: Float, shiftX: Float) -> (x: Int, y: Int, width: Int, height: Int, coverage: [UInt8]) {
        let scale = pixelSize / unitsPerEm
        var x0: Int32 = 0, y0: Int32 = 0, x1: Int32 = 0, y1: Int32 = 0
        stbtt_GetGlyphBitmapBoxSubpixel(info, glyph, scale, scale, shiftX, 0, &x0, &y0, &x1, &y1)
        let w = Int(x1 - x0), h = Int(y1 - y0)
        guard w > 0, h > 0 else { return (0, 0, 0, 0, []) }
        var coverage = [UInt8](repeating: 0, count: w * h)
        coverage.withUnsafeMutableBufferPointer { buffer in
            stbtt_MakeGlyphBitmapSubpixel(info, buffer.baseAddress, Int32(w), Int32(h), Int32(w), scale, scale, shiftX, 0, glyph)
        }
        return (Int(x0), Int(y0), w, h, coverage)
    }
}

/// Vertical measurements of a font at one size, in pixels.
public struct FontMetrics: Sendable {
    /// Height above the baseline.
    public var ascent: Double
    /// Depth below the baseline (positive).
    public var descent: Double
    /// Distance between baselines of consecutive lines.
    public var lineHeight: Double
}

public enum TextAlign: Sendable {
    case left, center, right
}

/// What the y coordinate given to `Canvas.fillText` refers to.
public enum TextBaseline: Sendable {
    /// The baseline the letters sit on.
    case alphabetic
    /// The top of the font's ascent: text hangs below y.
    case top
    /// Halfway between ascent and descent.
    case middle
    /// The bottom of the font's descent.
    case bottom
}
