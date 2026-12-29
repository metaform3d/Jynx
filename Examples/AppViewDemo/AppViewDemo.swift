import Jynx
import JynxUI
import Observation

/// Apps inside a UI. Each panel is an ordinary app (`App` or `AppContent`) shown with `AppView`: it gets its own
/// update, input and drawing, in its own coordinates, without knowing where it is. The host
/// shares state with them through `@Observable` models.
///
/// - The cube draws continuous frames; the sketch pad and counter draw only when they change.
/// - Click a panel (or Tab to it) to give it the keyboard. Keys it doesn't use come back to
///   the UI: Tab moves on, Escape leaves.
/// - The counter has a UI of its own (a `Layout` inside an `AppView` inside a `Layout`).
/// - The layout adapts to the window: a sidebar when wide, controls on top when narrower, one
///   column on a phone. The same apps are in all three, so they go on when it changes.
@main
struct AppViewDemo: App {
    static let config = AppConfig(title: "Apps in a UI", width: 1000, height: 700, frames: .onDemand)

    let context: AppContext
    let layout: Layout<SharedState>

    init(context: AppContext) {
        self.context = context
        let shared = SharedState()
        let cube = AppView(in: context) { try Cube(context: $0, shared: shared) }
        let sketchPad = AppView(in: context) { Sketch(context: $0, model: shared.sketch) }
        let counter = AppView(Counter.self, in: context)

        let cubePanel: UIElement<SharedState> = .panel("Cube", "Drag to turn · Space pauses", cube)
        let sketchPanel: UIElement<SharedState> = .panel("Sketch pad", "Scroll: brush · C clears", sketchPad).show(\.showSketch)
        let counterPanel: UIElement<SharedState> = .panel("Counter", "Its own UI", counter)
        let speed: UIElement<SharedState> = .slider(\.cubeSpeed, in: 0...3)
        let showSketch: UIElement<SharedState> = .toggle(\.showSketch, look: .switch)
        let strokeCount: UIElement<SharedState> = .text(\.sketch.strokeCount, .info)
        let clearSketch: UIElement<SharedState> = .button("Clear sketch", .secondary) { $0.sketch.strokes = [] }.enable(\.sketch.hasStrokes)
        let hint = "Click a panel for its keys · Tab moves on · Escape leaves"

        let sidebar: UIElement<SharedState> = .vStack(.sidebar, [
            .text("Cube speed"),
            speed,
            .hStack([showSketch, .text("Show sketch pad")]),
            strokeCount,
            clearSketch.hStretch(),
            .vSpacer(),
            .text("The panels are apps. The cube draws every frame; the others only when "
                  + "something changes, and a hidden panel draws nothing.", .info, .small),
        ]).frame(width: 190)
        let controlRows: UIElement<SharedState> = .vStack([
            .hStack([.text("Cube speed"), speed]),
            .hStack([showSketch, .text("Sketch pad"), .hSpacer(), strokeCount, clearSketch]),
        ])
        let bothPanels: UIElement<SharedState> = .hStack(.panels, alignment: .stretch, [cubePanel, sketchPanel])

        layout = Layout(shared, style: .app(.light), .vStack(.page, [
            // The hint beside the title when it fits, else under it.
            .firstFitting([
                .hStack([.text("Apps in a UI", .title), .hSpacer(), .text(hint, .info)]),
                .vStack([.text("Apps in a UI", .title), .text(hint, .info, .small)]),
            ]),
            // Wide: sidebar and panels. Medium: controls on top. Narrow (phones): one column.
            .firstFitting([
                .hStack(.panels, alignment: .stretch, [sidebar, .vStack(.panels, [bothPanels, counterPanel.frame(height: 190)])]),
                .vStack(.panels, [controlRows, bothPanels, counterPanel.frame(height: 190)]),
                .vStack(.panels, [controlRows, cubePanel, sketchPanel, counterPanel.frame(height: 190)]),
            ]),
        ]))
        layout.show(in: context)
    }

    func update(_ time: FrameTime) { layout.arrange(filling: context) }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: Theme.light.background) { _ in }
    }
}

extension UIElement<SharedState> {
    static func panel(_ title: String, _ hint: String, _ view: AppView) -> UIElement {
        .vStack(.panel, [.hStack([.text(title), .hSpacer(), .text(hint, .info, .small)]), .app(view)])
    }
}

@Observable @MainActor
final class SharedState {
    var cubeSpeed = 1.0
    var showSketch = true
    let sketch = SketchModel()
}

extension StyleTag {
    static let page = StyleTag("page")
    static let title = StyleTag("title")
    static let info = StyleTag("info")
    static let small = StyleTag("small")
    static let sidebar = StyleTag("sidebar")
    /// Panels beside or under each other.
    static let panels = StyleTag("panels")
    static let panel = StyleTag("panel")
    static let counter = StyleTag("counter")
    static let count = StyleTag("count")
}

extension StyleSheet {
    static func app(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(theme)
        sheet.add(.page) { $0.padding = EdgeInsets(all: 16); $0.gap.height = 12 }
        sheet.add(.title) { $0.text.size = 24 }
        sheet.add(.info) { $0.text.color = theme.mutedText }
        sheet.add(.small) { $0.text.size = 12 }
        sheet.add(.sidebar) { $0.gap.height = 10 }
        sheet.add(.panels) { $0.gap = Size(width: 12, height: 12) }
        sheet.add(.panel) {
            $0.padding = EdgeInsets(all: 10)
            $0.gap.height = 6
            $0.fill = theme.surface
            $0.cornerRadius = 10
        }
        sheet.add(.counter) { $0.padding = EdgeInsets(all: 16); $0.gap = Size(width: 16, height: 10) }
        sheet.add(.count) { $0.text.size = 44 }
        return sheet
    }
}

// MARK: - Cube: 3D, continuous frames, pointer capture

struct Cube: AppContent {
    static let config = AppConfig(frames: .continuous)

    let gpu: GPUContext
    let shared: SharedState
    let pipeline: RenderPipeline
    let vertices: GPUBuffer
    let indices: GPUBuffer
    let uniforms: GPUBuffer
    let bindGroup: BindGroup
    let overlay: Canvas
    let context: AppContext
    var angle: Float = 0
    var tilt: Float = 0.5
    var paused = false
    var dragFrom: (x: Double, y: Double)?
    var hovered = false

    init(context: AppContext, shared: SharedState) throws {
        self.context = context
        self.shared = shared
        gpu = context.gpu
        pipeline = gpu.makeRenderPipeline(RenderPipelineDescriptor(
            label: "cube",
            module: gpu.makeShaderModule(.cube, label: "cube"),
            vertexBuffers: [VertexBufferLayout(stride: 24, attributes: [
                VertexAttribute(format: .float32x3, offset: 0, location: 0),
                VertexAttribute(format: .float32x3, offset: 12, location: 1),
            ])],
            colorFormat: gpu.surfaceFormat, cullMode: .back, depth: DepthState(compare: .less)))
        let (v, i) = Self.mesh()
        vertices = gpu.makeBuffer(contents: v, usage: .vertex, label: "cube vertices")
        indices = gpu.makeBuffer(contents: i, usage: .index, label: "cube indices")
        uniforms = gpu.makeBuffer(size: MemoryLayout<Mat4>.size, usage: [.uniform, .copyDst], label: "mvp")
        bindGroup = gpu.makeBindGroup(pipeline: pipeline, group: 0, entries: [.buffer(0, uniforms)])
        overlay = Canvas(gpu: gpu)
    }

    mutating func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerDown(let p) where p.button == .primary:
            dragFrom = (p.x, p.y)
        case .pointerMove(let p):
            // The view keeps getting moves while the button is held, even outside it.
            guard let from = dragFrom else { return false }
            let s = Float(1 / (100 * context.displayScale))
            angle += Float(p.x - from.x) * s
            tilt = min(max(tilt + Float(p.y - from.y) * s, -1.5), 1.5)
            dragFrom = (p.x, p.y)
        case .pointerUp(let p) where p.button == .primary:
            dragFrom = nil
        case .pointerEnter: hovered = true
        case .pointerExit: hovered = false
        case .keyDown(.space, let isRepeat): if !isRepeat { paused.toggle() }
        case .focusLost: dragFrom = nil
        default: return false
        }
        return true
    }

    mutating func update(_ time: FrameTime) {
        if !paused, dragFrom == nil { angle += Float(time.delta * shared.cubeSpeed) }
    }

    func draw(_ frame: GPUFrame) {
        let aspect = Float(frame.width) / Float(max(frame.height, 1))
        let mvp = Mat4.perspective(fovY: 0.8, aspect: aspect, near: 0.1, far: 100)
            * Mat4.lookAt(eye: Vec3(0, 0, 4), target: Vec3(0, 0, 0))
            * Mat4.rotation(angle: tilt, axis: Vec3(1, 0, 0)) * Mat4.rotation(angle: angle, axis: Vec3(0, 1, 0))
        gpu.write([mvp], to: uniforms)
        frame.renderPass(clear: Color(hex: 0x15171C), clearDepth: 1) { pass in
            pass.setPipeline(pipeline)
            pass.setBindGroup(0, bindGroup)
            pass.setVertexBuffer(0, vertices)
            pass.setIndexBuffer(indices, format: .uint16)
            pass.drawIndexed(indexCount: 36)

            let s = context.displayScale
            var status = paused ? "Paused" : "Spinning"
            if context.isFocused { status += " · has the keyboard" }
            overlay.fillText(status, x: 10 * s, y: 20 * s, size: 13 * s, color: .white.opacity(hovered ? 0.95 : 0.6))
            overlay.render(in: pass)
        }
    }

    static func mesh() -> ([Float], [UInt16]) {
        let faces: [(Vec3, Vec3, Vec3, Vec3)] = [
            (Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(0.95, 0.35, 0.35)),
            (Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 1, 0), Vec3(0.35, 0.85, 0.85)),
            (Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0.40, 0.90, 0.40)),
            (Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1), Vec3(0.90, 0.40, 0.90)),
            (Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0.40, 0.55, 1.00)),
            (Vec3(0, 0, -1), Vec3(0, 1, 0), Vec3(1, 0, 0), Vec3(0.95, 0.85, 0.35)),
        ]
        var vertices: [Float] = [], indices: [UInt16] = []
        for (face, (n, u, v, c)) in faces.enumerated() {
            for corner in [n - u - v, n + u - v, n + u + v, n - u + v] {
                vertices += [corner.x * 0.8, corner.y * 0.8, corner.z * 0.8, c.x, c.y, c.z]
            }
            let b = UInt16(face * 4)
            indices += [b, b + 1, b + 2, b, b + 2, b + 3]
        }
        return (vertices, indices)
    }
}

// MARK: - Sketch pad: on-demand frames, local coordinates, enter/exit, scroll, keys

@Observable @MainActor
final class SketchModel {
    /// Strokes in points from the pad's top-left corner.
    var strokes: [[Vec2]] = []
    var cursor: Vec2?
    var brush = 4.0
    var focused = false

    var hasStrokes: Bool { !strokes.isEmpty }
    var strokeCount: String { hasStrokes ? strokes.count.counted("stroke") : "No strokes" }
}

struct Sketch: AppContent {
    let context: AppContext
    let model: SketchModel
    let canvas: Canvas
    var drawing = false

    init(context: AppContext, model: SketchModel) {
        self.context = context
        self.model = model
        canvas = Canvas(gpu: context.gpu)
    }

    /// Event positions are pixels within the pad; strokes are kept in points.
    func point(_ p: PointerEvent) -> Vec2 {
        Vec2(Float(p.x / context.displayScale), Float(p.y / context.displayScale))
    }

    mutating func handle(_ event: InputEvent) -> Bool {
        switch event {
        case .pointerEnter(let p):
            model.cursor = point(p)
        case .pointerExit:
            model.cursor = nil  // the pointer left the pad (or went over something in front of it)
        case .pointerDown(let p) where p.button == .primary:
            drawing = true
            model.strokes.append([point(p)])
        case .pointerMove(let p):
            model.cursor = point(p)
            if drawing { model.strokes[model.strokes.count - 1].append(point(p)) }
        case .pointerUp(let p) where p.button == .primary:
            drawing = false
        case .scroll(let s):
            model.brush = min(max(model.brush - s.dy / context.displayScale / 20, 1), 24)
        case .keyDown(Key.letter("C"), _):
            model.strokes = []
        case .focusGained:
            model.focused = true
        case .focusLost:
            model.focused = false
            drawing = false
        default:
            return false
        }
        return true
    }

    func draw(_ frame: GPUFrame) {
        let c = canvas, s = context.displayScale
        c.transform = .scale(x: s, y: s)  // draw in points
        let w = Double(frame.width) / s, h = Double(frame.height) / s
        if model.strokes.isEmpty {
            c.fillText("Draw here", x: w / 2, y: h / 2, size: 15, color: Color(hex: 0x9AA1AD), align: .center, baseline: .middle)
        }
        for stroke in model.strokes {
            guard let first = stroke.first else { continue }
            if stroke.count == 1 {
                c.fillCircle(x: Double(first.x), y: Double(first.y), radius: model.brush / 2, color: Color(hex: 0x3478F6))
                continue
            }
            var path = Path()
            path.move(to: Double(first.x), Double(first.y))
            for p in stroke.dropFirst() { path.line(to: Double(p.x), Double(p.y)) }
            c.stroke(path, color: Color(hex: 0x3478F6), lineWidth: model.brush)
        }
        if let cursor = model.cursor {
            c.strokeCircle(x: Double(cursor.x), y: Double(cursor.y), radius: model.brush / 2 + 1, color: Color(hex: 0x1D2330, alpha: 0.5), lineWidth: 1)
        }
        c.fillText(model.focused ? "C clears · has the keyboard" : "Click to use C",
                   x: 8, y: h - 8, size: 12, color: Color(hex: 0x6B7280))
        frame.renderPass(clear: Color(hex: 0xFBFBF8)) { pass in c.render(in: pass) }
    }
}

// MARK: - Counter: an embedded app with a UI of its own

@Observable @MainActor
final class CounterModel {
    var count = 0
    var step = 1.0

    var countText: String { "\(count)" }
    var stepText: String { "Step \(Int(step))" }
}

struct Counter: App {
    let context: AppContext
    let layout: Layout<CounterModel>

    init(context: AppContext) {
        self.context = context
        layout = Layout(CounterModel(), style: .app(.dark), .hStack(.counter, [
            .text(\.countText, .count).hAlign(.center).frame(width: 110),
            .vStack([
                .hStack([
                    .button("–") { $0.count -= Int($0.step) }.frame(width: 44),
                    .button("+") { $0.count += Int($0.step) }.frame(width: 44),
                    .button("Reset", .secondary) { $0.count = 0 },
                ]),
                .hStack([.text(\.stepText).frame(width: 60), .slider(\.step, in: 1...10, step: 1)]),
            ]),
        ]))
        layout.show(in: context)
    }

    func update(_ time: FrameTime) { layout.arrange(filling: context) }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: Theme.dark.background) { _ in }
    }
}
