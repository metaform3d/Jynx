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
        OnScreenKeyboard.isLikely = JSObject.global.matchMedia!("(hover: none) and (pointer: coarse)").matches.boolean ?? false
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

/// Keep the canvas's pixel size in step with its CSS size. `exact` is how many pixels the browser
/// says it covers, if it does.
@MainActor
func syncCanvasSize(_ gpu: GPUContext, exact: (width: Double, height: Double)? = nil) {
    let ratio = JSObject.global.devicePixelRatio.number ?? 1
    var width = (gpu.canvas["clientWidth"].number ?? 0) * ratio
    var height = (gpu.canvas["clientHeight"].number ?? 0) * ratio
    // These are off by up to half a CSS pixel. If they differ by more, Chrome is imitating another
    // device's scale, which the exact size leaves out.
    if let exact, abs(exact.width - width) <= ratio + 1, abs(exact.height - height) <= ratio + 1 {
        (width, height) = exact
    }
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
    var textInput: WebTextInput?
    /// The browser's own fields over the app's. Only on a phone or tablet.
    var textFields: WebTextFields?
    /// The last pointer position seen, for a cancelled press.
    var lastPointer: PointerEvent?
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
        // Touches are the app's: otherwise the browser takes a moving finger for panning or
        // zooming the page, and cancels the app's drag (a slider stops after the first move).
        canvas.style.object!.touchAction = .string("none")
        textInput = WebTextInput(canvas: canvas, send: { [unowned self] in send($0) }, onEnd: { [unowned self] in
            root.endTextInput()
            syncTextInput()
        })
        if OnScreenKeyboard.isLikely {
            textFields = WebTextFields(canvas: canvas, onChange: { [unowned self] in syncTextInput() }, onEnd: { [unowned self] in
                root.endTextInput()
                syncTextInput()
            })
        }
        Clipboard.writer = { [unowned self] in textInput?.copy($0) }
        // A press on the canvas would take the page's focus from the text input (closing the
        // on-screen keyboard), as the default action of the mouse event that follows it.
        listen(canvas, "mousedown", passive: false) { [self] e in
            if textInput?.isFocused == true || textFields?.isFocused == true { _ = e.preventDefault() }
        }
        // iOS shows the keyboard only for a focus made while handling these.
        listen(canvas, "touchend") { [self] _ in syncTextInput() }
        listen(canvas, "click") { [self] _ in
            textInput?.waitsForClick = false
            syncTextInput()
        }
        // Only the first finger is the pointer. Others would make it jump between them.
        listen(canvas, "pointerdown") { [self] e in
            guard e.isPrimary.boolean != false else { return }
            _ = canvas.setPointerCapture!(e.pointerId)  // keep getting moves and the release outside the canvas
            // When the page opens, or is returned to from another tab, iOS gives it the focus only
            // during the first tap: after `touchend`, but before `click`. Focusing the text input
            // before that doesn't bring up the keyboard, and it can't be focused again for `click`.
            textInput?.waitsForClick = OnScreenKeyboard.isLikely && JSObject.global.document.hasFocus().boolean == false
            send(.pointerDown(pointer(e, button: e.button.number)))
        }
        listen(canvas, "pointerup") { [self] e in
            guard e.isPrimary.boolean != false else { return }
            send(.pointerUp(pointer(e, button: e.button.number)))
        }
        // The browser or system took the pointer (rare with touch-action: none): end the press
        // where the pointer last was, so nothing stays pressed.
        listen(canvas, "pointercancel") { [self] e in
            guard e.isPrimary.boolean != false, var last = lastPointer else { return }
            last.button = .primary
            send(.pointerUp(last))
        }
        listen(canvas, "pointermove") { [self] e in
            guard e.isPrimary.boolean != false else { return }
            let pressed = Int(e.buttons.number ?? 0) & 1 != 0
            send(.pointerMove(pointer(e, button: pressed ? 0 : nil)))
        }
        listen(canvas, "pointerleave") { [self] e in
            if e.isPrimary.boolean != false { send(.pointerExit) }
        }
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
            guard let code = Self.keyCode(e) else { return }
            let key = e.key.string ?? ""
            // One of the browser's own fields does its own editing.
            if textFields?.contains(e.target.object) == true, !["Enter", "Tab", "Escape"].contains(key) { return }
            // In the text input, typing and Backspace reach the app through it (see WebTextInput).
            let inTextInput = textInput.map { e.target.object == $0.element } ?? false
            if inTextInput && key == "Backspace" { return }
            send(.keyDown(Key(code: code), isRepeat: e.repeat.boolean == true))
            if let command = Self.cutOrCopy(e) {
                // If the app has no use for it, the browser may.
                if send(.edit(command)) { _ = e.preventDefault() }
                return
            }
            let navigation = ["Tab", "Backspace", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight",
                              "Home", "End", "PageUp", "PageDown", "Enter"].contains(key)
            if navigation {
                _ = e.preventDefault()  // keep focus and scrolling in the app
                return
            }
            // Typed characters (e.key is the character itself); not shortcuts with Ctrl or Cmd.
            guard !inTextInput, e.ctrlKey.boolean != true, e.metaKey.boolean != true else { return }
            if key.count == 1 {
                send(.text(key))
                _ = e.preventDefault()  // e.g. Firefox's quick find on "/" or "'"
            }
        }
        listen(JSObject.global, "keyup") { [self] e in
            if let code = Self.keyCode(e) { send(.keyUp(Key(code: code))) }
        }
        // Pasting comes with its text here, from the keyboard or a menu, without asking permission.
        listen(JSObject.global, "paste", passive: false) { [self] e in
            if textFields?.contains(e.target.object) == true { return }
            guard let text = e.clipboardData.object?.getData?("text/plain").string, !text.isEmpty else { return }
            if send(.edit(.paste(text))) { _ = e.preventDefault() }  // or it would go into the text input too
        }
        // Files dragged over the canvas. On the window, as the browser's own text fields may be over it.
        // Without preventDefault() the browser would leave the app to show a dropped file, so that is
        // called even when nothing takes the files. "none" tells the user, and stops the drop.
        for type in ["dragenter", "dragover"] {
            listen(JSObject.global, type, passive: false) { [self] e in
                guard let drag = fileDrag(e) else { return context.fileDrops.leave() }
                _ = e.preventDefault()
                let isTaken = context.fileDrops.move(drag)
                e.dataTransfer.object?.dropEffect = .string(isTaken ? "copy" : "none")
            }
        }
        listen(JSObject.global, "dragleave") { [self] e in
            // Also comes when going from one element to another. Then there is a `relatedTarget`.
            if e.relatedTarget.object == nil { context.fileDrops.leave() }
        }
        listen(JSObject.global, "drop", passive: false) { [self] e in
            guard let drag = fileDrag(e) else { return context.fileDrops.leave() }
            _ = e.preventDefault()
            context.fileDrops.drop(Self.droppedFiles(e), at: drag)
            syncTextInput()
        }
        listen(JSObject.global, "blur") { [self] _ in
            leavePage()
            send(.focusLost)
        }
        listen(JSObject.global, "focus") { [self] _ in send(.focusGained) }
        // The page may be closed or discarded after either of these, without another chance to save.
        listen(JSObject.global, "pagehide") { _ in SavedState.saveAll() }
        listen(JSObject.global.document.object!, "visibilitychange") { [self] _ in
            SavedState.saveAll()
            frames.framesWereInterrupted()
            if JSObject.global.document.hidden.boolean == true { leavePage() } else { UserStore.syncAll() }
        }

        let resized = JSClosure { [self] args in
            let entry = args.first?[0] ?? .undefined
            MainActor.assumeIsolated {
                var exact: (width: Double, height: Double)?
                if let size = entry.devicePixelContentBoxSize.object?[0].object,
                   let width = size.inlineSize.number, let height = size.blockSize.number {
                    exact = (width, height)
                }
                syncCanvasSize(gpu, exact: exact)
                context.displayScale = JSObject.global.devicePixelRatio.number ?? 1
                frames.requestFrame()
                // Resizing the canvas cleared it. Drawing in the next animation frame would show it
                // empty until then: these come after that callback, just before the page is shown.
                draw(timestampMs: JSObject.global.document.timeline.currentTime.number ?? 0)
            }
            return .undefined
        }
        listeners.append(resized)
        // The size in CSS pixels is rounded, so with a scale such as 125% it can't tell exactly how
        // many pixels the canvas covers. With one too many or too few, the browser stretches it to
        // fit, by an amount that changes all the time while resizing. Safari has only that size.
        let observing = JSObject.global.Object.function!.new()
        if JSObject.global.ResizeObserverEntry.prototype.hasOwnProperty("devicePixelContentBoxSize").boolean == true {
            observing["box"] = .string("device-pixel-content-box")
        }
        _ = JSObject.global.ResizeObserver.function!.new(resized).observe!(canvas, observing)

        scheduleFrame()
    }

    @discardableResult
    private func send(_ event: InputEvent) -> Bool {
        let used = root.handle(event)
        syncTextInput()
        return used
    }

    /// The files a DOM drag event has over the canvas, or nil if it has none, or is elsewhere on the page.
    private func fileDrag(_ e: JSValue) -> FileDrag? {
        guard let transfer = e.dataTransfer.object, transfer.types.includes("Files").boolean == true else { return nil }
        let box = gpu.canvas.getBoundingClientRect!()
        let x = (e.clientX.number ?? 0) - (box.left.number ?? 0), y = (e.clientY.number ?? 0) - (box.top.number ?? 0)
        guard x >= 0, y >= 0, x < box.width.number ?? 0, y < box.height.number ?? 0 else { return nil }
        let types = Self.fileItems(transfer).map { $0.type.string ?? "" }
        let ratio = JSObject.global.devicePixelRatio.number ?? 1
        return FileDrag(x: x * ratio, y: y * ratio, mimeTypes: types.isEmpty ? nil : types)  // Safari lists none until the drop
    }

    private static func fileItems(_ transfer: JSObject) -> [JSObject] {
        guard let items = transfer.items.object else { return [] }
        return (0..<Int(items.length.number ?? 0)).compactMap { items[$0].object }.filter { $0.kind.string == "file" }
    }

    /// Can only be asked during the `drop` event. The files can be read later.
    private static func droppedFiles(_ e: JSValue) -> [DroppedFile] {
        guard let transfer = e.dataTransfer.object else { return [] }
        return fileItems(transfer).compactMap { item in
            let isFolder = item.webkitGetAsEntry?().object?.isDirectory.boolean == true
            return item.getAsFile!().object.map { DroppedFile($0, isFolder: isFolder) }
        }
    }

    /// Ctrl or Cmd with X or C: the key that types the letter, or the one in its place on a
    /// layout without Latin letters. (Paste has an event of its own.)
    private static func cutOrCopy(_ e: JSValue) -> EditCommand? {
        guard e.ctrlKey.boolean == true || e.metaKey.boolean == true,
              e.shiftKey.boolean != true, e.altKey.boolean != true else { return nil }
        let key = e.key.string ?? ""
        let isLatin = key.unicodeScalars.allSatisfy { $0.isASCII }
        switch isLatin ? key.lowercased() : e.code.string ?? "" {
        case "x", "KeyX": return .cut
        case "c", "KeyC": return .copy
        default: return nil
        }
    }

    /// On a phone, whoever is typing stops when the user goes to another tab or app. Focusing the
    /// text input again on return wouldn't bring the keyboard back, and then nor would a tap.
    private func leavePage() {
        guard OnScreenKeyboard.isLikely else { return }
        root.endTextInput()
        syncTextInput()
    }

    /// The text input follows where the app takes text, if anywhere.
    private func syncTextInput() {
        let whole = LayerGeometry(rect: Rect(x: 0, y: 0, width: Double(context.width), height: Double(context.height)))
        // The fields first: those they cover don't use the text input.
        if let textFields { textFields.sync(root.context.router.textFields()) }
        textInput?.sync(area: root.textInputArea(in: whole))
    }

    /// The physical key of a DOM key event, or nil to ignore the event: one that is part of an
    /// IME composition, or from an on-screen keyboard (no `code`), whose typing arrives through
    /// the text input instead. Their Enter, Tab and Escape still count.
    private static func keyCode(_ e: JSValue) -> String? {
        if e.isComposing.boolean == true || e.keyCode.number == 229 { return nil }
        if let code = e.code.string, !code.isEmpty { return code }
        let key = e.key.string ?? ""
        return ["Enter", "Tab", "Escape"].contains(key) ? key : nil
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
        let event = PointerEvent(x: (e.offsetX.number ?? 0) * ratio, y: (e.offsetY.number ?? 0) * ratio, button: mapped,
                                 isTouch: e.pointerType.string == "touch")
        lastPointer = event
        return event
    }

    private func scheduleFrame() {
        guard !framePending else { return }
        framePending = true
        _ = JSObject.global.requestAnimationFrame!(animationFrame!)
    }

    private func frame(timestampMs: Double) {
        framePending = false
        draw(timestampMs: timestampMs)
        syncTextInput()  // focus can move without an event (a field removed, or focused by the app)
        if frames.needsFrame { scheduleFrame() }
    }

    /// Draws, if a frame is needed. `timestampMs` is the same for everything between two displays
    /// of the page.
    private func draw(timestampMs: Double) {
        if frames.needsFrame {
            if renderWindowFrame(root, time: clock.tick(now: timestampMs / 1000, isContinuous: frames.isContinuing)) {
                framesDrawn += 1
                stats["frames"] = .number(Double(framesDrawn))
            }
        }
    }
}
#endif
