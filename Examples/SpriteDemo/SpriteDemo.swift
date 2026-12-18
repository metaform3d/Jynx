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

/// Sprites from a sprite sheet loaded from Assets/ball-sheet.png: animation frames, rotation
/// and scale around the pivot, tint / fade / dissolve, and smooth versus pixel-art filtering.
@main
struct SpriteDemo: App {
    static let config = AppConfig(title: "Sprite Demo", width: 800, height: 520, frames: .continuous)

    let canvas: Canvas
    let sheets = Sheets()
    var time = 0.0

    init(context: AppContext) {
        canvas = Canvas(gpu: context.gpu)
        let assets = Assets(context)
        Task { [sheets] in
            do {
                let texture = try await assets.image("ball-sheet.png")
                let cell = Rect(x: 0, y: 0, width: 32, height: 32)
                sheets.ball = Sprite(texture: texture, rect: cell, originX: 16, originY: 16, scale: 2)
                sheets.pixelBall = Sprite(texture: texture, rect: cell, originX: 16, originY: 16, scale: 2, filter: .nearest)
            } catch {
                sheets.error = "\(error)"
            }
        }
    }

    mutating func update(_ time: FrameTime) {
        self.time = time.elapsed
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

        frame.renderPass(clear: Color(hex: 0x1E2230)) { pass in canvas.render(in: pass) }
    }
}
