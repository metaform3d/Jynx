// Browser run loop: a <canvas> sized to the page; requestAnimationFrame only while frames are needed.
#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit
import JynxCore
import JynxGPU

@MainActor
enum PlatformRunner {
    static func run<A: App>(_ type: A.Type) {
        JavaScriptEventLoop.installGlobalExecutor()
        SavedState.appID = A.config.id
        Task { @MainActor in
            do {
                try await start(type)
            } catch {
                showError("\(error)")
            }
        }
    }

    private static func start<A: App>(_ type: A.Type) async throws {
        let document = JSObject.global.document
        document.title = .string(A.config.title)
        let canvas = document.getElementById("jynx-canvas").object ?? {
            let canvas = document.createElement("canvas").object!
            _ = document.body.appendChild(canvas)
            return canvas
        }()

        // `?preserve` keeps WebGL2's drawing buffer, so tests can read the canvas while the app idles.
        let preserve = pageParameters.has!("preserve").boolean ?? false
        let gpu = try await GPUContext.create(canvas: canvas, preference: graphicsPreference(), preserveDrawingBuffer: preserve)
        print("Jynx: drawing with \(gpu.backendName)")
        let frames = FrameScheduler(policy: A.config.frames)
        syncCanvasSize(gpu)
        let context = AppContext(gpu: gpu, frames: frames, width: gpu.width, height: gpu.height)
        context.displayScale = JSObject.global.devicePixelRatio.number ?? 1
        let root = try AppLayer(context: context) { try A(context: $0) }
        WebLoop(root: root).start()
    }

    /// `?gpu=webgl2` or `?gpu=webgpu` in the page URL forces one API (for testing).
    private static func graphicsPreference() -> WebGraphicsPreference {
        switch pageParameters.get!("gpu").string {
        case "webgl2": .webgl2
        case "webgpu": .webgpu
        default: .automatic
        }
    }

    /// The page URL's query parameters (`?gpu=webgl2&preserve`), parsed by the browser.
    /// (Not `String.contains`: that comes from _StringProcessing, which costs ~1 MB of wasm.)
    private static var pageParameters: JSObject {
        JSObject.global.URLSearchParams.function!.new(JSObject.global.location.search)
    }

    static func showError(_ message: String) {
        print("Jynx: \(message)")
        let document = JSObject.global.document
        let pre = document.createElement("pre")
        pre.id = .string("jynx-error")
        pre.textContent = .string("Jynx could not start.\n\n\(message)")
        _ = document.body.appendChild(pre)
    }
}

/// Keep the canvas's pixel size in step with its CSS size.
@MainActor
func syncCanvasSize(_ gpu: GPUContext) {
    let ratio = JSObject.global.devicePixelRatio.number ?? 1
    let width = (gpu.canvas["clientWidth"].number ?? 0) * ratio
    let height = (gpu.canvas["clientHeight"].number ?? 0) * ratio
    gpu.resize(width: Int(width.rounded()), height: Int(height.rounded()))
}

/// Owns the app. Schedules an animation frame only when the FrameScheduler needs one,
/// so an idle on-demand app does no work. The JS callbacks hold this object, keeping it alive.
@MainActor
final class WebLoop<A: App> {
    let root: AppLayer<A>
    var context: AppContext { root.context }
    var gpu: GPUContext { context.gpu }
    var frames: FrameScheduler { context.frames }
    var clock = FrameClock()
    var framePending = false
    var framesDrawn = 0
    var animationFrame: JSClosure?
    var listeners: [JSClosure] = []
    /// `window.__jynx`: frame count and backend, for tests and debugging.
    let stats: JSObject

    init(root: AppLayer<A>) {
        self.root = root
        stats = JSObject.global.Object.function!.new()
        stats["backend"] = .string(root.context.gpu.backendName)
        stats["frames"] = .number(0)
        JSObject.global["__jynx"] = .object(stats)
    }

    func start() {
        frames.onWake = { [unowned self] in self.scheduleFrame() }
        animationFrame = JSClosure { [self] args in
            let timestamp = args.first?.number ?? 0
            MainActor.assumeIsolated { self.frame(timestampMs: timestamp) }
            return .undefined
        }
        let canvas = gpu.canvas
        listen(canvas, "pointerdown") { [self] e in
            _ = canvas.setPointerCapture!(e.pointerId)  // keep getting moves and the release outside the canvas
            send(.pointerDown(pointer(e, button: e.button.number)))
        }
        listen(canvas, "pointerup") { [self] e in send(.pointerUp(pointer(e, button: e.button.number))) }
        listen(canvas, "pointermove") { [self] e in
            let pressed = Int(e.buttons.number ?? 0) & 1 != 0
            send(.pointerMove(pointer(e, button: pressed ? 0 : nil)))
        }
        listen(canvas, "pointerleave") { [self] _ in send(.pointerExit) }
        listen(canvas, "wheel", passive: false) { [self] e in
            _ = e.preventDefault()
            let ratio = JSObject.global.devicePixelRatio.number ?? 1
            // deltaMode: 0 pixels, 1 lines, 2 pages.
            let unit: Double
            switch Int(e.deltaMode.number ?? 0) {
            case 1: unit = 16 * ratio
            case 2: unit = Double(gpu.height)
            default: unit = ratio
            }
            send(.scroll(ScrollEvent(
                x: (e.offsetX.number ?? 0) * ratio, y: (e.offsetY.number ?? 0) * ratio,
                dx: (e.deltaX.number ?? 0) * unit, dy: (e.deltaY.number ?? 0) * unit)))
        }
        // Not passive: preventDefault() is ignored in a passive listener.
        listen(JSObject.global, "keydown", passive: false) { [self] e in
            let code = e.code.string ?? "Unknown"
            send(.keyDown(Key(code: code)))
            // Typed characters (e.key is the character itself); not shortcuts with Ctrl or Cmd.
            guard e.ctrlKey.boolean != true, e.metaKey.boolean != true else { return }
            let key = e.key.string ?? ""
            if key.count == 1 {
                send(.text(key))
                _ = e.preventDefault()  // e.g. Firefox's quick find on "/" or "'"
            } else if ["Tab", "Backspace", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight",
                        "Home", "End", "PageUp", "PageDown", "Enter"].contains(key) {
                _ = e.preventDefault()  // keep focus and scrolling in the app
            }
        }
        listen(JSObject.global, "keyup") { [self] e in send(.keyUp(Key(code: e.code.string ?? "Unknown"))) }
        listen(JSObject.global, "blur") { [self] _ in send(.focusLost) }
        listen(JSObject.global, "focus") { [self] _ in send(.focusGained) }
        // The page may be closed or discarded after either of these, without another chance to save.
        listen(JSObject.global, "pagehide") { _ in SavedState.saveAll() }
        listen(JSObject.global.document.object!, "visibilitychange") { _ in SavedState.saveAll() }

        let resized = JSClosure { [self] _ in
            MainActor.assumeIsolated {
                syncCanvasSize(gpu)
                context.displayScale = JSObject.global.devicePixelRatio.number ?? 1
                frames.requestFrame()
            }
            return .undefined
        }
        listeners.append(resized)
        _ = JSObject.global.ResizeObserver.function!.new(resized).observe!(canvas)

        scheduleFrame()
    }

    private func send(_ event: InputEvent) {
        _ = root.handle(event)
    }

    private func listen(_ target: JSObject, _ type: String, passive: Bool = true, _ handler: @escaping @MainActor (JSValue) -> Void) {
        let closure = JSClosure { args in
            let event = args.first ?? .undefined
            MainActor.assumeIsolated { handler(event) }
            return .undefined
        }
        listeners.append(closure)
        let options = JSObject.global.Object.function!.new()
        options["passive"] = .boolean(passive)
        _ = target.addEventListener!(type, closure, options)
    }

    /// DOM pointer event -> PointerEvent in canvas pixels. `button` is the DOM button number.
    private func pointer(_ e: JSValue, button: Double?) -> PointerEvent {
        let ratio = JSObject.global.devicePixelRatio.number ?? 1
        let mapped: PointerButton
        switch button.map(Int.init) {
        case nil: mapped = .none
        case 0: mapped = .primary
        case 1: mapped = .middle
        case 2: mapped = .secondary
        case let other?: mapped = .other(other)
        }
        return PointerEvent(x: (e.offsetX.number ?? 0) * ratio, y: (e.offsetY.number ?? 0) * ratio, button: mapped)
    }

    private func scheduleFrame() {
        guard !framePending else { return }
        framePending = true
        _ = JSObject.global.requestAnimationFrame!(animationFrame!)
    }

    private func frame(timestampMs: Double) {
        framePending = false
        if frames.needsFrame {
            if renderWindowFrame(root, time: clock.tick(now: timestampMs / 1000)) {
                framesDrawn += 1
                stats["frames"] = .number(Double(framesDrawn))
            }
        }
        if frames.needsFrame { scheduleFrame() }
    }
}
#endif
