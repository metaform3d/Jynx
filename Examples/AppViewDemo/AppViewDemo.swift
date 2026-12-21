import Jynx
import Observation

/// Apps inside a UI. Each panel is an ordinary app (`App` or `AppContent`) shown with `AppView`: it gets its own
/// update, input and drawing, in its own coordinates, without knowing where it is. The host
/// shares state with them through `@Observable` models.
///
/// - The cube draws continuous frames; the sketch pad and counter draw only when they change.
/// - Click a panel (or Tab to it) to give it the keyboard. Keys it doesn't use come back to
///   the UI: Tab moves on, Escape gives focus back.
/// - The counter has a UI of its own (a `UILayer` inside an `AppView` inside a `UILayer`).
/// - The layout adapts to the window (`SizeSelector`): a sidebar when wide, controls on top
///   when narrower, one column on a phone. The apps move between layouts in `Slot`s.
@main
struct AppViewDemo: App {
    static let config = AppConfig(title: "Apps in a UI", width: 1000, height: 700, frames: .onDemand)

    init(context: AppContext) {
        let shared = SharedState()
        let sketch = SketchModel()

        // The apps, made once. Each layout below shows them through a `Slot`, so switching
        // layouts moves them instead of starting new ones (the cube keeps turning, the count stays).
        let cube = AppView(in: context) { try Cube(context: $0, shared: shared) }
        let sketchPad = AppView(in: context) { Sketch(context: $0, model: sketch) }
        let counter = AppView(Counter.self, in: context)

        func panel(_ title: String, _ hint: String, _ view: AppView) -> Node {
            VStack(spacing: 6) {
                HStack {
                    Label(title)
                    Spacer()
                    Label(hint).font(size: 12).foreground(\.mutedText)
                }
                Slot(view).flex()
            }
            .padding(10)
            .background(\.surface, cornerRadius: 10)
            .flex()
        }
        func cubePanel() -> Node { panel("Cube", "Drag to turn · Space pauses", cube) }
        func sketchPanel() -> Node {
            panel("Sketch pad", "Scroll: brush · C clears", sketchPad).hidden(when: { !shared.showSketch })
        }
        func counterPanel() -> Node { panel("Counter", "Its own UI layer", counter) }

        // The controls, as a sidebar column or as two compact rows.
        func strokeCount() -> Node {
            Label { sketch.strokes.isEmpty ? "No strokes" : sketch.strokes.count.counted("stroke") }.foreground(\.mutedText)
        }
        func clearButton() -> Node {
            Button("Clear sketch", style: .secondary) { sketch.strokes = [] }.disabled { sketch.strokes.isEmpty }
        }
        func sidebar() -> Node {
            VStack(spacing: 10) {
                Label("Cube speed")
                Slider(value: Binding(shared, \.cubeSpeed), in: 0...3)
                Toggle("Show sketch pad", isOn: Binding(shared, \.showSketch), style: .switch)
                strokeCount()
                clearButton()
                Spacer()
                Label("The panels are apps. The cube draws every frame; the others only when "
                      + "something changes, and a hidden panel draws nothing.")
                    .font(size: 12).foreground(\.mutedText).wrap()
            }
            .frame(width: 190)
        }
        func controlRows() -> Node {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    Label("Cube speed")
                    Slider(value: Binding(shared, \.cubeSpeed), in: 0...3).flex()
                }
                HStack(spacing: 12) {
                    Toggle("Sketch pad", isOn: Binding(shared, \.showSketch), style: .switch)
                    Spacer()
                    strokeCount()
                    clearButton()
                }
            }
        }

        context.addLayer(UILayer(context: context) {
            VStack(spacing: 12) {
                // The hint beside the title when it fits, else under it.
                SizeSelector {
                    HStack {
                        Label("Apps in a UI").font(size: 24)
                        Spacer()
                        Label("Click a panel for its keys · Tab moves on · Escape leaves").foreground(\.mutedText)
                    }
                    VStack(spacing: 4) {
                        Label("Apps in a UI").font(size: 24)
                        Label("Click a panel for its keys · Tab moves on · Escape leaves")
                            .font(size: 12).foreground(\.mutedText).wrap()
                    }
                }

                // Wide: sidebar and panels. Medium: controls on top. Narrow (phones): one column.
                SizeSelector(.minWidths([780, 540])) {
                    HStack(spacing: 12, alignment: .stretch) {
                        sidebar()
                        VStack(spacing: 12) {
                            HStack(spacing: 12, alignment: .stretch) { cubePanel(); sketchPanel() }.flex()
                            counterPanel().frame(height: 190)
                        }
                        .flex()
                    }
                    VStack(spacing: 12) {
                        controlRows()
                        HStack(spacing: 12, alignment: .stretch) { cubePanel(); sketchPanel() }.flex()
                        counterPanel().frame(height: 190)
                    }
                    VStack(spacing: 10) {
                        controlRows()
                        cubePanel()
                        sketchPanel()
                        counterPanel().frame(height: 170)
                    }
                }
                .flex()
            }
            .padding(16)
        })
    }
}

@Observable @MainActor
final class SharedState {
    var cubeSpeed = 1.0
    var showSketch = true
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
        case .keyDown(.space): paused.toggle()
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
        case .keyDown(Key.letter("C")):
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

// MARK: - Counter: an embedded app with a UI layer of its own

@Observable @MainActor
final class CounterModel {
    var count = 0
    var step = 1.0
}

struct Counter: App {
    init(context: AppContext) {
        let model = CounterModel()
        context.addLayer(UILayer(context: context, theme: .dark) {
            HStack(spacing: 16) {
                Label { "\(model.count)" }.font(size: 44).frame(width: 110).textAlign(.center)
                VStack(spacing: 10) {
                    HStack {
                        Button("–") { model.count -= Int(model.step) }.frame(width: 44)
                        Button("+") { model.count += Int(model.step) }.frame(width: 44)
                        Button("Reset", style: .secondary) { model.count = 0 }
                    }
                    HStack {
                        Label { "Step \(Int(model.step))" }.frame(width: 60)
                        Slider(value: Binding(model, \.step), in: 1...10, step: 1).flex()
                    }
                }
                .flex()
            }
            .padding(16)
        })
    }
}
