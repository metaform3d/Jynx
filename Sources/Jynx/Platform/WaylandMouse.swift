// Works around SDL ending a mouse press too early on GNOME.
#if os(Linux)
import CJynxWayland
import CSDL3

/// Knows whether SDL's mouse button releases are real.
///
/// While a button is held, GNOME (Mutter 49 on) says that the pointer left the window as soon as it
/// touches the window's shadow or title bar. SDL then makes up a release, and drops the real one when
/// it comes, so a drag ends at the edge of the window. It also stops telling how far outside the pointer
/// is. (Seen in SDL 3.4.2; see
/// https://github.com/libsdl-org/SDL/issues/16592.) This listens to the mouse itself: a release that
/// isn't real is held back. Until the button is let go, this puts the moves in SDL's queue, and then the release.
///
/// On X11, or where SDL is right, it changes nothing.
@MainActor
enum WaylandMouse {
    private static var isWatching = false
    /// Buttons, by SDL's numbers, that SDL has reported as released but are still down.
    private static var held: Set<UInt8> = []
    /// The release that was held back, now at the pointer's last place.
    private static var last = SDL_MouseButtonEvent()
    /// Marks the moves made here.
    private static let ownMouse: SDL_MouseID = 0x4A59_4E58

    static func watch(_ window: OpaquePointer) {
        let properties = SDL_GetWindowProperties(window)
        guard !isWatching, let display = SDL_GetPointerProperty(properties, SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER, nil),
              let surface = SDL_GetPointerProperty(properties, SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, nil) else { return }
        // SDL dispatches Wayland on the main thread.
        isWatching = jynx_wayland_watch_mouse(display, surface, { code in
            MainActor.assumeIsolated { WaylandMouse.released(code) }
        }, { x, y in
            MainActor.assumeIsolated { WaylandMouse.moved(x: Float(x), y: Float(y)) }
        })
    }

    /// Whether the main button is down, though SDL says it isn't.
    static var isPrimaryHeld: Bool { held.contains(1) }

    private static func moved(x: Float, y: Float) {
        guard !held.isEmpty else { return }
        (last.x, last.y) = (x, y)
        var event = SDL_Event()
        event.motion.type = SDL_EVENT_MOUSE_MOTION
        event.motion.windowID = last.windowID
        event.motion.which = ownMouse
        (event.motion.x, event.motion.y) = (x, y)
        _ = SDL_PushEvent(&event)
    }

    /// Call for each move. Returns false for one to ignore, as SDL keeps it inside the window.
    static func isReal(_ event: SDL_MouseMotionEvent) -> Bool { held.isEmpty || event.which == ownMouse }

    /// Call for each button event. Returns false for a release that isn't real.
    static func isReal(_ event: SDL_MouseButtonEvent) -> Bool {
        guard isWatching, !event.down, let code = code(event.button), jynx_wayland_is_down(code) else {
            held.remove(event.button)
            return true
        }
        last = event
        held.insert(event.button)
        return false
    }

    private static func released(_ code: UInt32) {
        guard let button = held.first(where: { self.code($0) == code }) else { return }
        held.remove(button)
        var event = SDL_Event()
        event.button = last
        event.button.type = SDL_EVENT_MOUSE_BUTTON_UP
        event.button.button = button
        event.button.down = false
        _ = SDL_PushEvent(&event)
    }

    /// Linux's code for one of SDL's button numbers.
    private static func code(_ button: UInt8) -> UInt32? {
        switch button {
        case 1: 0x110  // left
        case 2: 0x112  // middle
        case 3: 0x111  // right
        default: nil
        }
    }
}
#endif
