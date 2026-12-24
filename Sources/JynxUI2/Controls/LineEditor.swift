import Jynx

/// Editing one line of text: a caret, a selection, and what keys and typing do to them. The
/// text itself is kept elsewhere, and passed in. Positions count characters.
public struct LineEditor: Equatable, Sendable {
    public private(set) var caret = 0
    /// The end of the selection that stays put while the caret moves; equal to `caret` when
    /// nothing is selected.
    private var anchor = 0

    public init() {}

    /// The selected characters (empty: just the caret).
    public var selection: Range<Int> { min(anchor, caret)..<max(anchor, caret) }

    /// Call before anything else if the text may have changed since the last time.
    public mutating func clamp(to text: String) {
        caret = min(caret, text.count)
        anchor = min(anchor, text.count)
    }

    public mutating func selectAll(of text: String) {
        anchor = 0
        caret = text.count
    }

    /// `extending` keeps the other end of the selection where it is.
    public mutating func move(to index: Int, extending: Bool = false) {
        caret = index
        if !extending { anchor = index }
    }

    public func selectedText(in text: String) -> String {
        String(Array(text)[selection.clamped(to: 0..<text.count)])
    }

    /// Puts `new` in place of the selection, or of `range`, with the caret after it. Line
    /// breaks and tabs become spaces, and other control characters are dropped.
    public mutating func replace(_ range: Range<Int>? = nil, with new: String = "", in text: inout String) {
        let new = new.split(omittingEmptySubsequences: true) { $0.isNewline || $0 == "\t" }.joined(separator: " ")
            .filter { !($0.asciiValue.map { $0 < 32 || $0 == 127 } ?? false) }
        var characters = Array(text)
        let range = (range ?? selection).clamped(to: 0..<characters.count)
        characters.replaceSubrange(range, with: new)
        text = String(characters)
        move(to: range.lowerBound + new.count)
    }

    /// What a key does. Returns false for keys that don't edit.
    public mutating func handle(_ key: Key, shift: Bool, in text: inout String) -> Bool {
        let count = text.count, selection = selection
        // Without Shift, an arrow first collapses the selection to its end on that side.
        let collapses = !shift && !selection.isEmpty
        switch key {
        case .backspace: replace(selection.isEmpty ? max(0, caret - 1)..<caret : selection, in: &text)
        case .delete: replace(selection.isEmpty ? caret..<min(count, caret + 1) : selection, in: &text)
        case .arrowLeft: move(to: collapses ? selection.lowerBound : max(0, caret - 1), extending: shift)
        case .arrowRight: move(to: collapses ? selection.upperBound : min(count, caret + 1), extending: shift)
        case .home: move(to: 0, extending: shift)
        case .end: move(to: count, extending: shift)
        default: return false
        }
        return true
    }
}
