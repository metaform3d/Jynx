import Jynx
import JynxUI2
import Testing

extension StyleTag {
    fileprivate static let button = StyleTag("button")
    fileprivate static let buttonRow = StyleTag("buttonRow")
    fileprivate static let secondary = StyleTag("secondary")
    fileprivate static let large = StyleTag("large")
    fileprivate static let hovered = StyleTag("hovered")
    fileprivate static let pressed = StyleTag("pressed")
    fileprivate static let unknown = StyleTag("unknown")
}

extension StyleSheet {
    fileprivate static func app(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(text: TextStyle(color: theme.text))
        sheet.add(.button) {
            $0.padding = EdgeInsets(horizontal: 14, vertical: 7)
            $0.fill = theme.accent
            $0.cornerRadius = 6
            $0.text.color = theme.onAccent
        }
        sheet.add(.buttonRow) { $0.gap = Size(width: 8, height: 6) }
        sheet.add(.secondary) { $0.fill = theme.control; $0.text.color = theme.text }
        sheet.add(.large) { $0.text.size = 20; $0.fill = theme.surface }
        sheet.add(.hovered) { $0.fill = $0.fill?.mixed(with: .black, 0.08) }
        return sheet
    }

    fileprivate func forTouch() -> StyleSheet {
        var sheet = self
        sheet.add(.button) { $0.minSize.height = 44; $0.fill = .white }
        sheet.add(.buttonRow) { $0.gap.width *= 2 }
        return sheet
    }
}

@Suite struct StyleTests {
    let theme = Theme.light
    let sheet = StyleSheet.app(.light)

    @Test func aTagChangesOnlyWhatItMentions() {
        var expected = sheet.style([.button])
        #expect(expected.cornerRadius == 6)
        expected.fill = theme.control
        expected.text.color = theme.text
        #expect(sheet.style([.button, .secondary]) == expected)
    }

    @Test func theLastTagWins() {
        #expect(sheet.style([.secondary, .large]).fill == theme.surface)
        #expect(sheet.style([.large, .secondary]).fill == theme.control)
        #expect(sheet.style([.large, .secondary]).text.size == 20)  // only `large` sets it
    }

    @Test func aStateAdjustsWhateverIsThere() {
        #expect(sheet.style([.button], states: [.hovered]).fill == theme.accent.mixed(with: .black, 0.08))
        #expect(sheet.style([.button, .secondary], states: [.hovered]).fill == theme.control.mixed(with: .black, 0.08))
        #expect(sheet.style([], states: [.hovered]).fill == nil)
    }

    @Test func statesCannotChangeSizes() {
        var sheet = sheet
        sheet.add(.pressed) {
            $0.padding = EdgeInsets(all: 50)
            $0.gap = Size(width: 50, height: 50)
            $0.minSize = Size(width: 50, height: 50)
            $0.text.size = 50
            $0.text.color = .black
            $0.outline = Outline(.black)
        }
        var expected = sheet.style([.button])
        expected.text.color = .black
        expected.outline = Outline(.black)
        #expect(sheet.style([.button], states: [.pressed]) == expected)
    }

    @Test func onlyTextPassesDown() {
        let outer = sheet.style([.button, .large])
        #expect(sheet.style([], inside: outer.text) == Style(text: outer.text))
        #expect(sheet.style([.secondary], inside: outer.text).text == TextStyle(size: 20, color: theme.text))
    }

    @Test func anOutermostElementGetsTheSheetsText() {
        #expect(StyleSheet.app(.dark).style([]) == Style(text: TextStyle(color: Theme.dark.text)))
    }

    @Test func anUnknownTagChangesNothing() {
        #expect(sheet.style([.unknown, .button, .unknown]) == sheet.style([.button]))
    }

    @Test func aVariationSaysOnlyWhatIsDifferent() {
        let touch = sheet.forTouch()
        #expect(touch.style([.button]).minSize.height == 44)
        #expect(touch.style([.button]).padding == sheet.style([.button]).padding)
        #expect(touch.style([.buttonRow]).gap == Size(width: 16, height: 6))
        #expect(touch.style([.button, .secondary]).fill == theme.control)  // still after all of `button`
        #expect(sheet.style([.buttonRow]).gap == Size(width: 8, height: 6))  // the original is as it was
    }
}
