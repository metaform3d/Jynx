import Jynx
import Observation

@Observable @MainActor
final class DemoModel {
    var hoveredCard: Int?
    var clicks = 0
    /// The picture shown: drop a file to change it.
    var image: GPUTexture?
    /// Files are being dragged over the app.
    var isDropPending = false
    var dropMessage = "Drop a PNG or JPEG file anywhere"

    func load(_ file: DroppedFile, _ gpu: GPUContext) async {
        do {
            image = try await file.image(gpu)
            dropMessage = file.name
        } catch {
            dropMessage = "\(error)"
        }
    }
}

/// Jynx2D tour: shapes, strokes, paths, text, an image, clipping and transforms.
/// Dropping an image file replaces the picture.
/// On-demand frames: hovering and clicking cards redraws; Space spins the badge (an animation).
@main
struct CanvasDemo: App {
    static let config = AppConfig(title: "Canvas Demo", width: 960, height: 680, frames: .onDemand)

    /// The demo is laid out for this size and scaled to fit the window.
    static let designWidth = 960.0, designHeight = 680.0
    static let cards = ["Shapes", "Paths", "Text", "Images"].enumerated().map { i, title in
        (title, Rect(x: 40 + Double(i) * 225, y: 560, width: 205, height: 80))
    }

    let context: AppContext
    let frames: FrameScheduler
    let canvas: Canvas
    let model = DemoModel()
    var spin: AnimationToken?
    var angle = 0.0

    init(context: AppContext) {
        self.context = context
        frames = context.frames
        canvas = Canvas(gpu: context.gpu)
        model.image = Self.makeImage(canvas)
    }

    /// Canvas units -> pixels: fit the design size into the app's area, centred.
    func layoutTransform() -> Transform2D {
        let width = Double(context.width), height = Double(context.height)
        let s = min(width / Self.designWidth, height / Self.designHeight)
        return Transform2D.translation(x: (width - Self.designWidth * s) / 2,
                                       y: (height - Self.designHeight * s) / 2)
            .concatenating(.scale(x: s, y: s))
    }

    mutating func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerMove(let e), .pointerDown(let e):
            guard let p = layoutTransform().inverted?.apply(x: e.x, y: e.y) else { return false }
            let card = Self.cards.firstIndex { $0.1.contains(x: p.x, y: p.y) }
            if card != model.hoveredCard { model.hoveredCard = card }
            if case .pointerDown = event, card != nil { model.clicks += 1 }
            return card != nil
        case .pointerExit:
            model.hoveredCard = nil
            return true
        case .keyDown(.space, let isRepeat):
            guard !isRepeat else { return true }
            if spin == nil { spin = frames.beginAnimation() } else { spin = nil }
            return true
        default:
            return false
        }
    }

    mutating func update(_ time: FrameTime) {
        if spin != nil { angle += time.delta * 1.5 }
    }

    func draw(_ frame: GPUFrame) {
        let c = canvas
        c.transform = layoutTransform()
        let ink = Color(hex: 0x1D2330), muted = Color(hex: 0x6B7280), accent = Color(hex: 0x3478F6)

        c.fillRoundedRect(x: 0, y: 0, width: Self.designWidth, height: Self.designHeight, radius: 18, color: Color(hex: 0xF6F7F9))
        c.fillText("Jynx2D", x: 40, y: 64, size: 40, color: ink)
        c.fillText("Immediate-mode shapes, paths, images and text, on WebGPU, WebGL2 and Vulkan.",
                   x: 40, y: 92, size: 15, color: muted)

        // Shapes.
        c.fillRect(x: 40, y: 130, width: 90, height: 70, color: Color(hex: 0xF25F5C))
        c.fillRoundedRect(x: 150, y: 130, width: 90, height: 70, radius: 16, color: Color(hex: 0xFFB400))
        c.fillCircle(x: 305, y: 165, radius: 36, color: Color(hex: 0x29B36B))
        c.fillEllipse(x: 410, y: 165, radiusX: 50, radiusY: 28, color: accent.opacity(0.85))
        c.fillCircle(x: 440, y: 150, radius: 22, color: Color(hex: 0xF25F5C).opacity(0.6))  // translucent overlap
        c.strokeRect(x: 490, y: 132, width: 86, height: 66, color: ink, lineWidth: 2)
        c.strokeRoundedRect(x: 596, y: 132, width: 86, height: 66, radius: 14, color: accent, lineWidth: 4)
        c.strokeCircle(x: 740, y: 165, radius: 33, color: Color(hex: 0x29B36B), lineWidth: 6)
        c.fill(Self.star(x: 850, y: 165, outer: 40, inner: 17), color: Color(hex: 0xFFB400))
        c.stroke(Self.star(x: 850, y: 165, outer: 40, inner: 17), color: ink, lineWidth: 1.5)

        // Lines: widths and caps.
        for (i, width) in [0.5, 1, 2, 4, 8].enumerated() {
            let y = 240 + Double(i) * 18
            c.drawLine(x0: 40, y0: y, x1: 240, y1: y + 6, color: ink, lineWidth: width, cap: i % 2 == 0 ? .butt : .square)
        }
        var wave = Path()
        wave.move(to: 270, 300)
        wave.cubic(to: 470, 300, control1: 320, 200, control2: 420, 400)
        wave.quad(to: 600, 250, control: 500, 240)  // continues the cubic's direction: no kink
        c.stroke(wave, color: accent, lineWidth: 3)
        var arc = Path()
        arc.arc(centerX: 680, centerY: 285, radius: 40, start: Double.pi, end: 0)
        c.stroke(arc, color: Color(hex: 0xF25F5C), lineWidth: 5, cap: .square)

        // Image: scaled, tinted, and a cut-out of it.
        if let image = model.image {
            let quarter = PixelRect(x: image.width / 4, y: image.height / 4, width: image.width / 2, height: image.height / 2)
            c.drawImage(image, x: 760, y: 230, width: 80, height: 80)
            c.drawImage(image, x: 850, y: 230, width: 70, height: 70, tint: Color.white.opacity(0.5))
            c.drawImage(image, x: 850, y: 305, width: 30, height: 30, source: quarter)
        }
        c.fillText(model.dropMessage, x: 920, y: 352, size: 12, color: muted, align: .right)

        // Text sizes, alignment, and accented characters.
        var y = 370.0
        for size in [10.0, 12, 14, 18, 24] {
            c.fillText("\(Int(size)) px — The quick brown fox jumps over the lazy dog.", x: 40, y: y, size: size, color: ink)
            y += size * 1.45
        }
        c.fillText("Café, naïve façade, Ærø, Łódź: ½ ¾ € ™ • “quotes”…", x: 40, y: y + 8, size: 16, color: accent)
        c.drawLine(x0: 760, y0: 360, x1: 760, y1: 450, color: muted.opacity(0.5))
        c.fillText("left", x: 760, y: 380, size: 14, color: ink, align: .left)
        c.fillText("centre", x: 760, y: 405, size: 14, color: ink, align: .center)
        c.fillText("right", x: 760, y: 430, size: 14, color: ink, align: .right)

        // Clipping: a box whose contents overflow.
        c.withState {
            c.clip(x: 560, y: 470, width: 150, height: 60)
            c.fillRect(x: 560, y: 470, width: 150, height: 60, color: Color(hex: 0xE8EEF9))
            c.fillCircle(x: 700, y: 520, radius: 45, color: accent.opacity(0.4))
            c.fillText("Clipped text runs past the edge", x: 568, y: 506, size: 18, color: ink)
        }
        c.strokeRect(x: 560, y: 470, width: 150, height: 60, color: accent, lineWidth: 1)

        // A rotating badge with rotated text (Space starts and stops it).
        c.withState {
            c.translate(x: 830, y: 495)
            c.rotate(angle - 0.25)
            c.fillRoundedRect(x: -70, y: -24, width: 140, height: 48, radius: 24, color: ink)
            c.fillText(spin == nil ? "Space: spin" : "Spinning", x: 0, y: 0, size: 16, color: .white, align: .center, baseline: .middle)
        }

        // Cards: hover and click (state in an @Observable model, so changes redraw).
        for (i, (title, rect)) in Self.cards.enumerated() {
            let hovered = model.hoveredCard == i
            c.fillRoundedRect(x: rect.x, y: rect.y + 3, width: rect.width, height: rect.height, radius: 12, color: Color.black.opacity(0.06))
            c.fillRoundedRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height, radius: 12,
                              color: hovered ? Color(hex: 0xEAF1FE) : .white)
            c.strokeRoundedRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height, radius: 12,
                                color: hovered ? accent : Color(hex: 0xD9DDE3), lineWidth: hovered ? 2 : 1)
            c.fillText(title, x: rect.x + 18, y: rect.y + 34, size: 18, color: ink)
            c.fillText(hovered ? "Clicks so far: \(model.clicks)" : "Hover or click me", x: rect.x + 18, y: rect.y + 58, size: 13, color: muted)
        }

        if model.isDropPending {
            c.fillRoundedRect(x: 0, y: 0, width: Self.designWidth, height: Self.designHeight, radius: 18, color: accent.opacity(0.12))
            c.strokeRoundedRect(x: 3, y: 3, width: Self.designWidth - 6, height: Self.designHeight - 6, radius: 16, color: accent, lineWidth: 6)
        }

        frame.renderPass(clear: Color(hex: 0xDDE1E7)) { pass in
            c.render(in: pass)
        }
    }

    static func star(x: Double, y: Double, outer: Double, inner: Double) -> Path {
        Path { path in
            for i in 0..<10 {
                let r = i % 2 == 0 ? outer : inner
                let a = Double(i) * Double.pi / 5 - Double.pi / 2
                if i == 0 { path.move(to: x + r * cos(a), y + r * sin(a)) } else { path.line(to: x + r * cos(a), y + r * sin(a)) }
            }
            path.close()
        }
    }

    /// 64 x 64 RGBA: a colour gradient checkerboard inside a soft-edged circle.
    static func makeImage(_ canvas: Canvas) -> GPUTexture {
        let size = 64
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let i = (y * size + x) * 4
                let check = (x / 8 + y / 8) % 2 == 0
                let dx = Double(x) - 31.5, dy = Double(y) - 31.5
                let edge = min(max(32 - (dx * dx + dy * dy).squareRoot(), 0), 1)
                pixels[i] = UInt8(check ? 40 + x * 3 : 250)
                pixels[i + 1] = UInt8(check ? 80 + y * 2 : 240 - y)
                pixels[i + 2] = UInt8(check ? 220 : 120)
                pixels[i + 3] = UInt8(edge * 255)
            }
        }
        return canvas.makeImage(width: size, height: size, rgba: pixels, label: "demo image")
    }
}

extension CanvasDemo: FileDropTarget {
    var droppableFiles: [FileType] { [.image] }

    func fileDragChanged(_ drag: FileDrag?) {
        let isPending = drag != nil
        if model.isDropPending != isPending { model.isDropPending = isPending }
    }

    func filesDropped(_ files: [DroppedFile], at drag: FileDrag) {
        Task { [model, gpu = context.gpu] in await model.load(files[0], gpu) }
    }

    func filesRefused(_ files: [DroppedFile]) {
        model.dropMessage = "\(files[0].name) isn't a PNG or JPEG"
    }
}
