import Jynx
@testable import JynxUI2
import Observation
import Testing

extension StyleTag {
    fileprivate static let red = StyleTag("red")
    fileprivate static let padded = StyleTag("padded")
    fileprivate static let large = StyleTag("large")
    fileprivate static let loose = StyleTag("loose")
}

/// Everything that can change in a layout.
@Observable @MainActor
private final class ChangingModel {
    var title = "a title of several words"
    var note = "a note"
    var isRed = false
    var isPadded = false
    var isLarge = false
    var isLoose = false
    var isDark = false
    var isShown = true
    var isInnerShown = true
    var list = TestList(["one", "two", "three"])
    var current = TestModel()
    var maybe: TestModel?
    var sheet: StyleSheet {
        var sheet = StyleSheet(isDark ? .dark : .light)
        sheet.add(.red) { $0.fill = Color(r: 1, g: 0, b: 0); $0.text.color = .white }
        sheet.add(.padded) { $0.padding = EdgeInsets(top: 3, left: 5, bottom: 7, right: 11); $0.minSize.width = 90 }
        sheet.add(.large) { $0.text.size = 22 }
        sheet.add(.loose) { $0.gap = Size(width: 13, height: 17) }
        return sheet
    }
}

/// The same numbers in every run, so that a failure can be repeated.
private struct FixedRandom: RandomNumberGenerator {
    var state: UInt64 = 1
    mutating func next() -> UInt64 {  // SplitMix64
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// A layout keeps what it worked out before for the parts that didn't change.
@MainActor
@Suite struct KeptLayoutTests {
    private let model = ChangingModel()

    private func ui() -> UIElement<ChangingModel> {
        let item: UIElement<TestModel> = .hStack([.text(\.title), .hSpacer(), .text(\.names[0]).show(\.hasCount)])
        return .vStack([
            .firstFitting([
                .hStack([.text(\.title).keepWidth(), .hSpacer(), .button(\.note, .secondary) { _ in }.tag(.padded, when: \.isPadded)]),
                .vStack([.text(\.title), .hStack([.text(\.note), .button("b") { _ in }]).tag(.loose, when: \.isLoose)]),
            ]),
            UIElement.grid(columns: 2, [
                .text(\.note), .text(\.title).tag(.large, when: \.isLarge),
                UIElement.text("inner").show(\.isInnerShown).tag(.red, when: \.isRed), .text(\.note).hAlign(.end),
            ]).tag(.loose, when: \.isLoose).show(\.isShown),
            UIElement.list(item, \.list).tag(.red, when: \.isRed).hStretch(),
            .layout(item, \.current),
            UIElement.layout(item, \.maybe).padding(4),
            .vSpacer(),
            UIElement.vStack([.text(\.title), .text(\.note)]).centered().tag(.large, when: \.isLarge).scrolling(),
        ])
    }

    private func change(_ random: inout some RandomNumberGenerator) {
        let words = ["", "a", "some words", "a longer line of words that may well have to wrap", "thirteen"]
        func other() -> TestModel {
            let other = TestModel()
            other.title = words.randomElement(using: &random)!
            return other
        }
        switch Int.random(in: 0..<16, using: &random) {
        case 0: model.title = words.randomElement(using: &random)!
        case 1: model.note = words.randomElement(using: &random)!
        case 2: model.isRed.toggle()
        case 3: model.isPadded.toggle()
        case 4: model.isLarge.toggle()
        case 5: model.isLoose.toggle()
        case 6: model.isShown.toggle()
        case 7: model.isInnerShown.toggle()
        case 8: model.isDark.toggle()
        case 9: model.list.items.shuffle(using: &random)
        case 10: if model.list.items.count > 1 { model.list.items.removeFirst() }
        case 11: if model.list.items.count < 6 { model.list.items.append(other()) }
        case 12: model.list.items.randomElement(using: &random)?.count = Int.random(in: 0...1, using: &random)
        case 13: model.current = other()
        case 14: model.maybe = model.maybe == nil ? other() : nil
        default: model.list.behaviors = [[], .move, [.move, .delete]].randomElement(using: &random)!
        }
    }

    private func rects(_ junction: Junction) -> [Rect] { [junction.rect] + junction.shownChildren.flatMap(rects) }

    @Test func isTheSameAsALayoutFromScratch() {
        var random = FixedRandom()
        let kept = Layout(model, style: \.sheet, ui())
        var area = Rect(x: 0, y: 0, width: 400, height: 400), scale = 1.0, shrink = 1.0
        for step in 0..<200 {
            switch Int.random(in: 0..<8, using: &random) {
            case 0: area = Rect(x: Double.random(in: 0...20, using: &random), y: 3, width: [150, 260, 400, 700].randomElement(using: &random)!,
                                height: [120, 300, 500].randomElement(using: &random)!)
            case 1: shrink = [1, 0.8, 0.5].randomElement(using: &random)!
            case 2: scale = [1, 2].randomElement(using: &random)!
            default: for _ in 0..<Int.random(in: 1...3, using: &random) { change(&random) }
            }
            let new = Layout(model, style: \.sheet, ui())
            let fits = kept.arrange(in: area, scale: scale, shrinkingTo: shrink)
            #expect(fits == new.arrange(in: area, scale: scale, shrinkingTo: shrink))
            guard rects(kept.root) == rects(new.root) else {
                Issue.record("step \(step): kept \(rects(kept.root)), from scratch \(rects(new.root))")
                return
            }
        }
    }

    @Test func aNewColourMovesNothing() {
        let layout = Layout(model, style: \.sheet, ui())
        let area = Rect(x: 0, y: 0, width: 400, height: 400)
        layout.arrange(in: area)
        model.isRed = true
        layout.arrange(in: area)
        model.isDark = true
        layout.arrange(in: area)
        #expect(layout.layoutCount == 1)
        model.isLarge = true
        layout.arrange(in: area)
        #expect(layout.layoutCount == 2)
    }
}
