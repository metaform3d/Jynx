import Jynx

/// Colours, font and sizes the built-in controls use.
public struct Theme: Sendable, Equatable {
    public var font: Font = .default
    public var fontSize = 14.0
    public var cornerRadius = 6.0

    public var background = Color(hex: 0xF3F4F6)
    /// Cards, text fields: things on top of the background.
    public var surface = Color.white
    public var text = Color(hex: 0x1D2330)
    public var mutedText = Color(hex: 0x6B7280)
    public var accent = Color(hex: 0x3478F6)
    /// Text and marks on top of `accent`.
    public var onAccent = Color.white
    public var border = Color(hex: 0xD1D5DB)
    /// Secondary buttons, slider tracks, switches that are off.
    public var control = Color(hex: 0xE5E7EB)
    public var divider = Color(hex: 0xE5E7EB)
    public var focusRing = Color(hex: 0x3478F6, alpha: 0.55)

    public init() {}

    public static let light = Theme()

    public static func == (a: Theme, b: Theme) -> Bool {
        a.font === b.font && a.fontSize == b.fontSize && a.cornerRadius == b.cornerRadius
            && a.background == b.background && a.surface == b.surface && a.text == b.text
            && a.mutedText == b.mutedText && a.accent == b.accent && a.onAccent == b.onAccent
            && a.border == b.border && a.control == b.control && a.divider == b.divider && a.focusRing == b.focusRing
    }

    public static let dark: Theme = {
        var t = Theme()
        t.background = Color(hex: 0x16181D)
        t.surface = Color(hex: 0x23262D)
        t.text = Color(hex: 0xE8EAED)
        t.mutedText = Color(hex: 0x9AA0A6)
        t.accent = Color(hex: 0x5B9BFF)
        t.onAccent = Color(hex: 0x0B1220)
        t.border = Color(hex: 0x3A3F48)
        t.control = Color(hex: 0x343841)
        t.divider = Color(hex: 0x2E3238)
        t.focusRing = Color(hex: 0x5B9BFF, alpha: 0.6)
        return t
    }()
}
