// Native run loop: SDL3 window and events, wgpu-native for drawing.
#if os(Linux)
import CSDL3
import JynxCore
import JynxGPU

@MainActor
enum PlatformRunner {
    static func run<A: App>(_ type: A.Type) {
        installMainExecutor()  // before any Task exists
        repairLaunchEnvironment()
        SavedState.appID = A.config.id
        defer { SavedState.saveAll() }  // changes still waiting for their save task
        guard SDL_Init(SDL_INIT_VIDEO) else {
            print("Jynx: SDL_Init failed: \(String(cString: SDL_GetError()))")
            return
        }
        defer { SDL_Quit() }
        SDLMainExecutor.shared.attach(wakeEventType: SDL_RegisterEvents(1))

        let config = A.config
        // SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY (their SDL_UINT64_C macros don't import).
        let flags: SDL_WindowFlags = 0x20 | 0x2000
        guard let window = SDL_CreateWindow(config.title, Int32(config.width), Int32(config.height), flags) else {
            print("Jynx: SDL_CreateWindow failed: \(String(cString: SDL_GetError()))")
            return
        }
        defer { SDL_DestroyWindow(window) }
        WindowIcon.set(on: window, from: Assets.nativeLocations(sourceFile: config.sourceFile))
        WaylandMouse.watch(window)
        // Debug builds: window sizes for previewing mobile layouts, in the desktop's tray.
        let devMenu = DevMenu.isWanted ? DevMenu(window: window, title: config.title) : nil

        do {
            try withExtendedLifetime(devMenu) { try loop(type, window: window, servicingTray: devMenu != nil) }
        } catch {
            print("Jynx: \(error)")
        }
    }

    /// `servicingTray`: wake at least every 100 ms while idle, since SDL handles tray menu
    /// clicks while it pumps events.
    private static func loop<A: App>(_ type: A.Type, window: OpaquePointer, servicingTray: Bool) throws {
        var pixelWidth: Int32 = 0, pixelHeight: Int32 = 0
        SDL_GetWindowSizeInPixels(window, &pixelWidth, &pixelHeight)
        let gpu = try GPUContext(source: surfaceSource(window), width: Int(pixelWidth), height: Int(pixelHeight))
        // JYNX_CAPTURE saves the first frame as an image, or frame JYNX_CAPTURE_FRAME (counting from 0).
        var capture = getenv("JYNX_CAPTURE").map { String(cString: $0) }
        let captureFrame = getenv("JYNX_CAPTURE_FRAME").flatMap { Int(String(cString: $0)) } ?? 0
        let frames = FrameScheduler(policy: A.config.frames)
        let context = AppContext(gpu: gpu, frames: frames, width: Int(pixelWidth), height: Int(pixelHeight))
        context.displayScale = Double(SDL_GetWindowDisplayScale(window))
        _ = SDL_StartTextInput(window)  // deliver typed text as SDL_EVENT_TEXT_INPUT
        Clipboard.writer = { _ = SDL_SetClipboardText($0) }
        let root = try AppLayer(context: context) { try A(context: $0) }
        let executor = SDLMainExecutor.shared
        var clock = FrameClock()
        var limits = RunLimits()
        var event = SDL_Event()

        while true {
            executor.drain()
            if frames.needsFrame {
                // A frame is due: take whatever input is waiting, then draw.
                while SDL_PollEvent(&event) {
                    if !handle(event, root: root, window: window) { return limits.report() }
                }
            } else if SDL_WaitEventTimeout(&event, servicingTray ? trayWait(limits.waitTimeoutMs()) : limits.waitTimeoutMs()) {
                // Idle: sleep until input, a window event, or a main-actor job (which posts a wake event).
                repeat {
                    if !handle(event, root: root, window: window) { return limits.report() }
                } while SDL_PollEvent(&event)
            }
            executor.drain()
            if limits.reached { return limits.report() }

            if frames.needsFrame {
                let time = clock.tick(now: Double(SDL_GetTicksNS()) / 1e9, isContinuous: frames.isContinuing)
                // Presenting with vsync (FIFO) paces this loop while frames keep coming.
                if let path = capture, limits.framesDrawn >= captureFrame {
                    gpu.capturePath = path
                    capture = nil
                }
                if renderWindowFrame(root, time: time) { limits.framesDrawn += 1 }
            }
        }
    }

    /// At most 100 ms (-1 means forever).
    private static func trayWait(_ timeout: Int32) -> Int32 {
        timeout < 0 ? 100 : min(timeout, 100)
    }

    /// Returns false to quit.
    private static func handle<A: App>(_ event: SDL_Event, root: AppLayer<A>, window: OpaquePointer) -> Bool {
        let context = root.context, gpu = context.gpu, frames = context.frames
        func send(_ event: InputEvent) { _ = root.handle(event) }
        let scale = Double(SDL_GetWindowPixelDensity(window))
        switch SDL_EventType(event.type) {
        case SDL_EVENT_QUIT:
            return false
        case SDL_EVENT_WINDOW_CLOSE_REQUESTED:
            // SDL only turns the last window closing into SDL_EVENT_QUIT when no tray
            // icon exists, so with the developer menu up the close button needs this.
            return false
        case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED:
            gpu.resize(width: Int(event.window.data1), height: Int(event.window.data2))
            frames.requestFrame()
        case SDL_EVENT_WINDOW_EXPOSED:
            frames.requestFrame()
        case SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED:
            context.displayScale = Double(SDL_GetWindowDisplayScale(window))
            frames.requestFrame()
        case SDL_EVENT_WINDOW_MOUSE_LEAVE:
            send(.pointerExit)
        case SDL_EVENT_WINDOW_FOCUS_GAINED:
            send(.focusGained)
        case SDL_EVENT_WINDOW_FOCUS_LOST:
            send(.focusLost)
        case SDL_EVENT_TEXT_INPUT:
            if let text = event.text.text { send(.text(String(cString: text))) }
        case SDL_EVENT_MOUSE_WHEEL:
            // A wheel notch is about three 16-point lines. SDL's y is positive away from the user.
            let flip: Float = event.wheel.direction == SDL_MOUSEWHEEL_FLIPPED ? -1 : 1
            let step = 48 * scale
            send(.scroll(ScrollEvent(
                x: Double(event.wheel.mouse_x) * scale, y: Double(event.wheel.mouse_y) * scale,
                dx: Double(event.wheel.x * flip) * step, dy: Double(-event.wheel.y * flip) * step)))
        case SDL_EVENT_MOUSE_BUTTON_DOWN, SDL_EVENT_MOUSE_BUTTON_UP:
            guard WaylandMouse.isReal(event.button) else { break }
            let isPrimary = event.button.button == 1  // SDL_BUTTON_LEFT
            let pointer = PointerEvent(
                x: Double(event.button.x) * scale, y: Double(event.button.y) * scale,
                button: pointerButton(Int(event.button.button)), isTouch: isFinger(event.button.which, isPrimary: isPrimary))
            send(event.type == SDL_EVENT_MOUSE_BUTTON_DOWN.rawValue ? .pointerDown(pointer) : .pointerUp(pointer))
        case SDL_EVENT_MOUSE_MOTION:
            guard WaylandMouse.isReal(event.motion) else { break }
            let pressed = event.motion.state & 1 != 0 || WaylandMouse.isPrimaryHeld  // SDL_BUTTON_LMASK
            send(.pointerMove(PointerEvent(
                x: Double(event.motion.x) * scale, y: Double(event.motion.y) * scale,
                button: pressed ? .primary : .none, isTouch: isFinger(event.motion.which, isPrimary: pressed))))
        case SDL_EVENT_KEY_DOWN:
            send(.keyDown(key(scancode: event.key.scancode.rawValue), isRepeat: event.key.repeat))
            if let command = editCommand(event.key) { send(.edit(command)) }
        case SDL_EVENT_KEY_UP:
            send(.keyUp(key(scancode: event.key.scancode.rawValue)))
        // A drag over the window: begin, positions, then at a drop its files, and always complete.
        // Nothing says what is being dragged (it may even be text), and there is no way to refuse it.
        case SDL_EVENT_DROP_BEGIN:
            droppedPaths = []
        case SDL_EVENT_DROP_POSITION:
            context.fileDrops.move(FileDrag(x: Double(event.drop.x) * scale, y: Double(event.drop.y) * scale))
        case SDL_EVENT_DROP_FILE:
            if let path = event.drop.data { droppedPaths.append(String(cString: path)) }
        case SDL_EVENT_DROP_COMPLETE:
            let files = droppedPaths.map { DroppedFile(path: $0) }
            droppedPaths = []
            if files.isEmpty {
                context.fileDrops.leave()  // left the window, or it was text
            } else {
                context.fileDrops.drop(files, at: FileDrag(x: Double(event.drop.x) * scale, y: Double(event.drop.y) * scale))
            }
        default:
            break  // includes the executor's wake event: its only job is to end the wait
        }
        return true
    }

    /// The files of the drop being delivered: each comes in an event of its own.
    private static var droppedPaths: [String] = []

    /// SDL_TOUCH_MOUSEID: a finger, which SDL also reports as a mouse.
    private static let touchMouse = ~SDL_MouseID(0)

    /// Whether a press or drag counts as a finger's. While the developer menu has touch on, the
    /// mouse's primary button does too, so that a drag scrolls as it would on the device.
    private static func isFinger(_ mouse: SDL_MouseID, isPrimary: Bool) -> Bool {
        mouse == touchMouse || (isPrimary && OnScreenKeyboard.isLikely)
    }

    /// Ctrl with X, C or V: the key that types the letter, wherever the keyboard layout has it.
    private static func editCommand(_ event: SDL_KeyboardEvent) -> EditCommand? {
        let mod = UInt32(event.mod)
        // Ctrl (0xC0) without Shift (0x3), Alt (0x300) or Super (0xC00).
        guard mod & 0xC0 != 0, mod & 0xF03 == 0 else { return nil }
        switch event.key {
        case 0x78: return .cut   // SDLK_X
        case 0x63: return .copy  // SDLK_C
        case 0x76:               // SDLK_V
            guard SDL_HasClipboardText(), let text = SDL_GetClipboardText() else { return nil }
            defer { SDL_free(text) }
            return .paste(String(cString: text))
        default: return nil
        }
    }

    private static func pointerButton(_ sdlButton: Int) -> PointerButton {
        switch sdlButton {
        case 1: return .primary    // SDL_BUTTON_LEFT
        case 2: return .middle     // SDL_BUTTON_MIDDLE
        case 3: return .secondary  // SDL_BUTTON_RIGHT
        default: return .other(sdlButton)
        }
    }

    /// SDL scancode -> browser-style `KeyboardEvent.code` name (USB HID usage numbers).
    static func key(scancode: UInt32) -> Key {
        let s = Int(scancode)
        switch s {
        case 4...29: return Key(code: "Key" + String(UnicodeScalar(UInt8(65 + s - 4))))
        case 30...38: return Key(code: "Digit\(s - 29)")
        case 39: return Key(code: "Digit0")
        case 58...69: return Key(code: "F\(s - 57)")
        case 89...97: return .numpad(s - 88)
        case 98: return .numpad(0)
        default: break
        }
        let names: [Int: String] = [
            40: "Enter", 41: "Escape", 42: "Backspace", 43: "Tab", 44: "Space",
            45: "Minus", 46: "Equal", 47: "BracketLeft", 48: "BracketRight", 49: "Backslash",
            51: "Semicolon", 52: "Quote", 53: "Backquote", 54: "Comma", 55: "Period", 56: "Slash",
            73: "Insert", 74: "Home", 75: "PageUp", 76: "Delete", 77: "End", 78: "PageDown",
            79: "ArrowRight", 80: "ArrowLeft", 81: "ArrowDown", 82: "ArrowUp",
            83: "NumLock", 84: "NumpadDivide", 85: "NumpadMultiply", 86: "NumpadSubtract", 87: "NumpadAdd",
            88: "NumpadEnter", 99: "NumpadDecimal", 103: "NumpadEqual", 133: "NumpadComma",
            224: "ControlLeft", 225: "ShiftLeft", 226: "AltLeft", 227: "MetaLeft",
            228: "ControlRight", 229: "ShiftRight", 230: "AltRight", 231: "MetaRight",
        ]
        return Key(code: names[s] ?? "Unknown")
    }

    /// The native window handles wgpu needs, for whichever video driver SDL picked.
    private static func surfaceSource(_ window: OpaquePointer) throws -> SurfaceSource {
        let props = SDL_GetWindowProperties(window)
        let driver = String(cString: SDL_GetCurrentVideoDriver())
        switch driver {
        case "wayland":
            if let display = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER, nil),
               let surface = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, nil) {
                return .wayland(display: display, surface: surface)
            }
        case "x11":
            if let display = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, nil) {
                let window = SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0)
                return .xlib(display: display, window: UInt64(window))
            }
        default:
            break
        }
        throw GPUError.unavailable("unsupported SDL video driver '\(driver)'")
    }
}

/// For automated runs: JYNX_FRAME_LIMIT=N quits after N drawn frames,
/// JYNX_RUN_SECONDS=S quits after S seconds. Either one prints a summary on exit.
private struct RunLimits {
    let frameLimit = SDL_getenv("JYNX_FRAME_LIMIT").flatMap { Int(String(cString: $0)) }
    let seconds = SDL_getenv("JYNX_RUN_SECONDS").flatMap { Double(String(cString: $0)) }
    let start = SDL_GetTicksNS()
    var framesDrawn = 0

    var elapsed: Double { Double(SDL_GetTicksNS() - start) / 1e9 }

    var reached: Bool {
        if let frameLimit, framesDrawn >= frameLimit { return true }
        if let seconds, elapsed >= seconds { return true }
        return false
    }

    /// How long an idle loop may sleep: forever, or until the time limit.
    func waitTimeoutMs() -> Int32 {
        guard let seconds else { return -1 }
        return Int32(max(0, (seconds - elapsed) * 1000).rounded(.up))
    }

    func report() {
        guard frameLimit != nil || seconds != nil else { return }
        let elapsed = self.elapsed
        print("Jynx: drew \(framesDrawn) frames in \(elapsed) s (\(Int(Double(framesDrawn) / elapsed)) fps)")
    }
}
#endif
