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
/// don't count.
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
        context.addLayer(field)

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
        let dt = time.delta, size = Self.fieldSize, frame = Int(time.elapsed * 8)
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
