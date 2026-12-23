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
public final class TextLayer: PlaceableLayer {
    public var placement = LayerPlacement.fill
    /// The exact width it was laid out at: `placement` is rounded to whole pixels.
    private var width = 0.0
    @ObservationIgnored private let flow: @MainActor () -> TextFlow
    @ObservationIgnored private let color: @MainActor () -> Color
    @ObservationIgnored private let canvas: Canvas

    public init(_ app: AppContext, _ flow: @escaping @MainActor () -> TextFlow, color: @escaping @MainActor () -> Color) {
        canvas = Canvas(gpu: app.gpu)
        self.flow = flow
        self.color = color
    }

    public func placed(size: Size, children: [Rect]) { width = size.width }

    public func hitTest(x: Double, y: Double) -> Bool { false }

    public func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        let flow = flow()
        let color = color()
        let m = flow.font.metrics(size: flow.size)
        canvas.draw(frame, in: geometry) { _ in
            for (i, line) in flow.lines(at: width).enumerated() {
                canvas.fillText(line, x: 0, y: Double(i) * m.lineHeight + (m.lineHeight - m.ascent - m.descent) / 2,
                                size: flow.size, color: color, font: flow.font, align: .left, baseline: .top)
            }
        }
    }
}

extension UIElement {
    /// Text in a colour of the theme.
    public static func text(_ text: String, size: Double = 14, color: KeyPath<Theme, Color> = \.text) -> UIElement {
        let flow = TextFlow(text, size: size)
        return UIElement(flow) { context in
            TextLayer(context.app, { flow }, color: { context.state().dimmed(context.theme()[keyPath: color]) })
        }
    }

    /// Text from the model. The UI is laid out again when it changes.
    public static func text(_ path: KeyPath<Model, String>, size: Double = 14, color: KeyPath<Theme, Color> = \.text) -> UIElement {
        text(path, size) { _ in color }
    }

    /// Text whose colour depends on the model, which says which of the theme's to use:
    ///
    ///     extension Task { var titleColor: KeyPath<Theme, Color> { isDone ? \.mutedText : \.text } }
    ///     ... .text(\.title, color: \.titleColor)
    public static func text(_ path: KeyPath<Model, String>, size: Double = 14, color: KeyPath<Model, KeyPath<Theme, Color>>) -> UIElement {
        text(path, size) { $0[keyPath: color] }
    }

    private static func text(_ path: KeyPath<Model, String>, _ size: Double, _ color: @escaping @MainActor (Model) -> KeyPath<Theme, Color>) -> UIElement {
        UIElement(sizedBy: path, { TextFlow($0, size: size) }) { context in
            let text = context.value(path)
            return TextLayer(context.app, { TextFlow(text(), size: size) },
                             color: { context.state().dimmed(context.theme()[keyPath: color(context.model)]) })
        }
    }
}
