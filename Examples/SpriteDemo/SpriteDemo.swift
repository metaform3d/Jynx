import Jynx
import Observation

/// What loads after startup: the sprites, or why they couldn't be made.
@Observable @MainActor
final class Sheets {
    /// 8 frames of 32 x 32, 4 to a row, pivot in the middle.
    var ball: Sprite?
    /// The same sheet, sampled for pixel art.
    var pixelBall: Sprite?
    var error: String?
}

/// The pause menu's settings. `speed` applies; `draftSpeed` is what the slider edits until OK.
@Observable @MainActor
final class PauseSettings {
    var speed = 1.0
    var draftSpeed = 1.0
}

/// What each sprite in the field keeps: its velocity, in field units per second, and how
/// much of a click's white flash is left (1 just clicked, fading to 0).
struct Drift {
    var dx: Double
    var dy: Double
    var flash = 0.0
}

/// Sprites from a sprite sheet loaded from Assets/ball-sheet.png: animation frames, rotation
/// and scale around the pivot, tint / fade / dissolve, and smooth versus pixel-art filtering,
/// drawn directly with a Canvas. On the right, a SpriteLayer: 400 retained sprites drifting
/// across a field bigger than the panel, drawn back to front by zIndex, with hidden ones and
/// those outside the panel skipped. Click a ball to flash it: the clear corners of its square
/// don't count. Pause (Escape) opens a modal menu: the demo stops behind it, blurred and dimmed.
@main
struct SpriteDemo: App {
    static let config = AppConfig(title: "Sprite Demo", width: 1100, height: 520, frames: .continuous)
    /// The field the panel's sprites drift in: ±fieldSize in the layer's units.
    static let fieldSize = 600.0

    let canvas: Canvas
    let sheets = Sheets()
    let context: AppContext
    /// Pinned to the window's right edge; (0, 0) in its middle.
    let field: SpriteLayer<Int, Drift>
    let settings = PauseSettings()
    var time = 0.0

    init(context: AppContext) {
        self.context = context
        canvas = Canvas(gpu: context.gpu)
        field = SpriteLayer(context: context, placement: LayerPlacement(
            size: LayerSize { p in Size(width: 260, height: p.height - 40) },
            pin: .middleRight, offset: LayerOffset(x: -20, y: 0), origin: .middleCenter))
        field.takesPointer = true
        field.onInput = { [unowned field] event in
            guard case .pointerDown(let p) = event, let id = field.sprite(atX: p.x, y: p.y) else { return false }
            field.update(id) { $0.data.flash = 1 }
            return true
        }
        // The panel is a group: the sprite layer sets its place, and a caption strip sits on top of
        // it. Clicks on the strip's empty part go through to the balls under it.
        let caption = UILayer(context: context, theme: .dark, opaque: false, placement: LayerPlacement(
            size: LayerSize { p in Size(width: p.width, height: 30) }, pin: .topLeft)) {
            HStack {
                Label("Click a ball to flash it").font(size: 12)
                    .padding(horizontal: 8, vertical: 4).background(Color(hex: 0x000000, alpha: 0.55), cornerRadius: 6)
                Spacer()
            }.padding(6)
        }
        context.addLayer(GroupLayer(context: context, root: field, sublayers: [caption]))
        Self.addPauseMenu(context, settings: settings, field: field, sheets: sheets)

        let assets = Assets(context)
        Task { [sheets, field] in
            do {
                let (texture, mask) = try await assets.maskedImage("ball-sheet.png")
                let cell = Rect(x: 0, y: 0, width: 32, height: 32)
                let ball = Sprite(texture: texture, mask: mask, rect: cell, originX: 16, originY: 16, scale: 2)
                sheets.ball = ball
                sheets.pixelBall = Sprite(texture: texture, rect: cell, originX: 16, originY: 16, scale: 2, filter: .nearest)
                Self.fill(field, with: ball)
            } catch {
                sheets.error = "\(error)"
            }
        }
    }

    /// A Pause button over the demo, and the modal layers it opens.
    static func addPauseMenu(_ context: AppContext, settings: PauseSettings, field: SpriteLayer<Int, Drift>, sheets: Sheets) {
        context.addLayer(UILayer(context: context, theme: .dark, opaque: false) {
            VStack(alignment: .start, justify: .end) {
                Button("Pause (Esc)", style: .secondary) { showPauseMenu(context, settings: settings) }
            }.padding(16)
        })

        // Transparent outside the panel, so the blurred demo shows around it. Clicks there
        // still don't reach the demo: a modal takes all the input.
        context.addModalLayer("pause", UILayer(context: context, theme: .dark, opaque: false) {
            VStack(alignment: .center, justify: .center) {
                VStack(spacing: 16) {
                    HStack {
                        Label("Paused").font(size: 22)
                        Spacer()
                        DismissButton(.cancel)
                    }
                    Label("The demo stops while this menu is open and carries on where it was. "
                          + "Escape or the X cancels; the check mark applies the speed.").wrap().foreground(\.mutedText)
                    Grid(columns: [.auto(alignment: .end), .flex(), .fixed(44, alignment: .end)]) {
                        Label("Speed")
                        Slider(value: Binding(settings, \.draftSpeed), in: 0.25...3, step: 0.25)
                        Label { "\(settings.draftSpeed.formatted1)x" }
                    }
                    HStack {
                        Button("Scatter the balls…", style: .secondary) {
                            // A second modal stacks on this one; it closes first.
                            context.showModalLayer("confirm", [.fade]) { result in
                                if result == .ok, let ball = sheets.ball {
                                    field.removeAll()
                                    fill(field, with: ball)
                                }
                            }
                        }
                        Spacer()
                        DismissButtons()
                    }
                }
                .padding(20).frame(width: 380).background(\.surface, cornerRadius: 14).border(\.border)
            }.padding(16)
        })

        context.addModalLayer("confirm", UILayer(context: context, theme: .dark, opaque: false) {
            VStack(alignment: .center, justify: .center) {
                VStack(spacing: 14) {
                    Label("Scatter all 400 balls to new places?").wrap()
                    HStack { Spacer(); DismissButtons() }
                }
                .padding(18).frame(width: 300).background(\.surface, cornerRadius: 12).border(\.border)
            }
        })
    }

    static func showPauseMenu(_ context: AppContext, settings: PauseSettings) {
        settings.draftSpeed = settings.speed
        // The demo stops (and draws on demand) while the menu is up, blurred and dimmed behind it.
        context.showModalLayer("pause", [.onDemand, .fade, .blur]) { result in
            if result == .ok { settings.speed = settings.draftSpeed }
        }
    }

    mutating func handle(_ event: InputEvent) -> Bool {
        guard case .keyDown(.escape) = event else { return false }
        Self.showPauseMenu(context, settings: settings)
        return true
    }

    /// 400 sprites at random places in the field. Nearer ones are bigger, faster and have a
    /// higher zIndex, so they draw over farther ones; every tenth is hidden.
    static func fill(_ field: SpriteLayer<Int, Drift>, with ball: Sprite) {
        var random = SystemRandomNumberGenerator()
        for id in 0..<400 {
            let distance = Double.random(in: 0...1, using: &random)
            let r = { Double.random(in: -fieldSize...fieldSize, using: &random) }
            let speed = 40 + 60 * (1 - distance)
            let heading = Double.random(in: 0..<(2 * .pi), using: &random)
            field.add(id, sprite: ball,
                      info: SpriteInfo(x: r(), y: r(), scale: 0.3 + 0.5 * (1 - distance), index: id % 8,
                                       dissolve: 0.6 * distance),  // far away: fainter
                      zIndex: 1 - distance, isHidden: id % 10 == 0,
                      data: Drift(dx: speed * cos(heading), dy: speed * sin(heading)))
        }
    }

    mutating func update(_ time: FrameTime) {
        self.time = time.elapsed
        let dt = time.delta * settings.speed, size = Self.fieldSize, frame = Int(time.elapsed * 8)
        field.updateAll { id, sprite in
            sprite.info.x += sprite.data.dx * dt
            sprite.info.y += sprite.data.dy * dt
            // Wrap around the field's edges.
            if sprite.info.x > size { sprite.info.x -= 2 * size } else if sprite.info.x < -size { sprite.info.x += 2 * size }
            if sprite.info.y > size { sprite.info.y -= 2 * size } else if sprite.info.y < -size { sprite.info.y += 2 * size }
            sprite.info.index = (frame + id) % 8
            sprite.data.flash = max(0, sprite.data.flash - 2 * dt)
            sprite.info.fade = sprite.data.flash
            sprite.info.tint = Color(r: sprite.data.flash, g: sprite.data.flash, b: sprite.data.flash)
        }
    }

    func draw(_ frame: GPUFrame) {
        guard let ball = sheets.ball, let pixelBall = sheets.pixelBall else {
            canvas.fillText(sheets.error ?? "Loading…", x: 24, y: 40, size: 15, color: Color(hex: 0xC8CCD8))
            frame.renderPass(clear: Color(hex: 0x1E2230)) { pass in canvas.render(in: pass) }
            return
        }
        let frameIndex = Int(time * 8) % 8
        let label = { (text: String, y: Double) in
            canvas.fillText(text, x: 24, y: y, size: 15, color: Color(hex: 0xC8CCD8))
        }

        label("Frames 0-7 (two rows of four in the sheet)", 34)
        for i in 0..<8 { canvas.drawSprite(ball, x: 60 + Double(i) * 80, y: 80, index: i) }

        label("Animated, rotating and scaling around the pivot", 154)
        for i in 0..<4 {
            let phase = time + Double(i) * 0.6
            canvas.drawSprite(ball, x: 100 + Double(i) * 180, y: 210, angle: phase, scale: 0.75 + 0.35 * sin(phase * 2),
                              index: frameIndex)
        }

        label("tint · flash (fade + white tint) · dissolve · fade 0.6 + red tint", 294)
        let pulse = 0.5 + 0.5 * sin(time * 3)
        canvas.drawSprite(ball, x: 100, y: 350, index: frameIndex, tint: Color(r: 0.3 * pulse, g: 0.3 * pulse, b: 0))
        canvas.drawSprite(ball, x: 280, y: 350, index: frameIndex, tint: Color(r: pulse, g: pulse, b: pulse), fade: pulse)
        canvas.drawSprite(ball, x: 460, y: 350, index: frameIndex, dissolve: pulse)
        canvas.drawSprite(ball, x: 640, y: 350, index: frameIndex, tint: Color(r: 0.8, g: 0.1, b: 0.1), fade: 0.6)

        label("Scaled up 3x: linear filter · nearest filter", 420)
        canvas.drawSprite(ball, x: 300, y: 474, scale: 1.5, index: 2)
        canvas.drawSprite(pixelBall, x: 500, y: 474, scale: 1.5, index: 2)

        // The sprite layer's panel: a frame around it, and how much culling saved.
        if let panel = context.geometry(of: field)?.rect {
            canvas.fillRect(x: panel.x, y: panel.y, width: panel.width, height: panel.height, color: Color(hex: 0x141824))
            canvas.strokeRect(x: panel.x - 0.5, y: panel.y - 0.5, width: panel.width + 1, height: panel.height + 1,
                              color: Color(hex: 0x3A4058))
            canvas.fillText("SpriteLayer: drew \(field.drawnCount) of \(field.count) (\(field.count / 10) hidden)",
                            x: panel.x, y: panel.y - 8, size: 13, color: Color(hex: 0xC8CCD8))
        }

        frame.renderPass(clear: Color(hex: 0x1E2230)) { pass in canvas.render(in: pass) }
    }
}

extension Double {
    /// One decimal place, or two when needed ("1.5", "0.25").
    var formatted1: String {
        let hundredths = Int((self * 100).rounded())
        let whole = hundredths / 100, rest = hundredths % 100
        if rest == 0 { return "\(whole)" }
        return rest % 10 == 0 ? "\(whole).\(rest / 10)" : "\(whole).\(rest < 10 ? "0" : "")\(rest)"
    }
}
