import Jynx
import Observation

/// Text, broken into lines at spaces to fit the width it gets.
/// It prefers to be on one line, and can shrink to its longest word.
public struct TextFlow: Arrangement {
    public var text: String
    public var font: Font
    public var size: Double

    public init(_ text: String, font: Font = .default, size: Double = 14) {
        self.text = text
        self.font = font
        self.size = size
    }

    public func width(children: [Extent]) -> Extent {
        func widest(_ parts: [Substring]) -> Double { parts.map { font.width(of: String($0), size: size) }.max() ?? 0 }
        return Extent(min: widest(text.split { $0 == " " || $0 == "\n" }), preferred: widest(text.split(separator: "\n")))
    }

    public func height(at width: Double, children: [Extent]) -> Extent {
        Extent(min: Double(lines(at: width).count) * font.metrics(size: size).lineHeight)
    }

    public func lines(at width: Double) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).flatMap { paragraph in
            var lines: [String] = []
            var line = ""
            for word in paragraph.split(separator: " ") {
                let longer = line.isEmpty ? String(word) : line + " " + word
                // The margin allows for rounding, at exactly the preferred width.
                if !line.isEmpty, font.width(of: longer, size: size) > width + 0.01 {
                    lines.append(line)
                    line = String(word)
                } else {
                    line = longer
                }
            }
            return lines + [line]
        }
    }
}

/// Draws a `TextFlow`. The pointer goes through it, to whatever it labels.
@Observable @MainActor
public final class TextLayer: PlaceableLayer, CachedDrawing {
    public let cache = DrawCache()
    public var placement = LayerPlacement.fill
    /// The exact width it was laid out at: `placement` is rounded to whole pixels.
    private var width = 0.0
    @ObservationIgnored private let flow: @MainActor () -> TextFlow
    @ObservationIgnored private let color: @MainActor () -> Color

    public init(_ flow: @escaping @MainActor () -> TextFlow, color: @escaping @MainActor () -> Color) {
        self.flow = flow
        self.color = color
    }

    public func placed(size: Size, children: [Rect]) { width = size.width }

    public func hitTest(x: Double, y: Double) -> Bool { false }

    public func draw(_ target: SharedDrawContext) {
        let flow = flow()
        let color = color()
        let m = flow.font.metrics(size: flow.size)
        let canvas = target.canvas
        for (i, line) in flow.lines(at: width).enumerated() {
            canvas.fillText(line, x: 0, y: Double(i) * m.lineHeight + (m.lineHeight - m.ascent - m.descent) / 2,
                            size: flow.size, color: color, font: flow.font, align: .left, baseline: .top)
        }
    }
}

extension UIElement {
    /// Text. How it looks comes from its tags, `.text("Tasks", .title)`, or from the element
    /// around it; `size` and `color` (one of the theme's) go before both.
    public static func text(_ text: String, _ tags: StyleTag..., size: Double? = nil, color: KeyPath<Theme, Color>? = nil) -> UIElement {
        self.text({ _ in text }, size) { _ in color }.tagged(tags.map { ($0, nil) })
    }

    /// Text from the model. The UI is laid out again when it changes.
    public static func text(_ path: KeyPath<Model, String>, _ tags: StyleTag..., size: Double? = nil, color: KeyPath<Theme, Color>? = nil) -> UIElement {
        text({ $0[keyPath: path] }, size) { _ in color }.tagged(tags.map { ($0, nil) })
    }

    /// Text whose colour depends on the model, which says which of the theme's to use:
    ///
    ///     extension Task { var titleColor: KeyPath<Theme, Color> { isDone ? \.mutedText : \.text } }
    ///     ... .text(\.title, color: \.titleColor)
    public static func text(_ path: KeyPath<Model, String>, size: Double? = nil, color: KeyPath<Model, KeyPath<Theme, Color>>) -> UIElement {
        text({ $0[keyPath: path] }, size) { $0[keyPath: color] }
    }

    private static func text(_ text: @escaping @MainActor (Model) -> String, _ size: Double?,
                             _ color: @escaping @MainActor (Model) -> KeyPath<Theme, Color>?) -> UIElement {
        func flow(_ model: Model, _ style: TextStyle) -> TextFlow { TextFlow(text(model), font: style.font, size: size ?? style.size) }
        return UIElement(reading: { flow($0, $1.text) }) { context in
            TextLayer({ flow(context.model, context.layoutStyle().text) }, color: {
                let style = context.style(textColor: color(context.model).map { context.theme()[keyPath: $0] })
                return style.dimmed(style.text.color)
            })
        }
    }
}
