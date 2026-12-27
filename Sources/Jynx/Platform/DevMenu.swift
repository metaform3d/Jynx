// A developer menu in the desktop's tray (the top bar on Ubuntu), for native debug builds:
// it changes the window without touching what the app draws.
#if os(Linux)
import CSDL3
import JynxCore

/// A screen size to preview the app at, in points (CSS pixels, as a mobile browser reports
/// them), portrait.
struct DeviceSize {
    let name: String
    let width: Int
    let height: Int
    let browser: Browser

    /// The height a page loses in the device's usual browser with its toolbars showing (as
    /// they stay on a page that doesn't scroll), in points: status bar, address and tool bars,
    /// home indicator or navigation bar. Approximate: they vary with OS version and settings.
    enum Browser {
        /// Safari on an iPhone with Face ID (status bar, bottom address bar, home indicator).
        case iPhone
        /// Safari on an iPhone with a home button.
        case iPhoneHomeButton
        /// Chrome on Android with gesture navigation (status bar, address bar, gesture bar).
        case android
        /// Safari on an iPad (status bar, tab and address bar).
        case iPad

        func heightLost(landscape: Bool) -> Int {
            switch (self, landscape) {
            case (.iPhone, false): 190
            case (.iPhoneHomeButton, false): 120
            case (.iPhone, true), (.iPhoneHomeButton, true): 50  // the status bar hides; a compact address bar
            case (.android, false): 105
            case (.android, true): 80
            case (.iPad, _): 75
            }
        }
    }

    /// Common phone and tablet screens, in full. The "Browser toolbars" menu item takes off
    /// what the browser covers.
    static let presets = [
        DeviceSize(name: "Galaxy S24", width: 360, height: 780, browser: .android),
        DeviceSize(name: "iPhone SE", width: 375, height: 667, browser: .iPhoneHomeButton),
        DeviceSize(name: "iPhone 15 / 16", width: 393, height: 852, browser: .iPhone),
        DeviceSize(name: "Pixel 8", width: 412, height: 915, browser: .android),
        DeviceSize(name: "iPhone 15 Pro Max", width: 430, height: 932, browser: .iPhone),
        DeviceSize(name: "iPad mini", width: 744, height: 1133, browser: .iPad),
        DeviceSize(name: "iPad Air 11\"", width: 820, height: 1180, browser: .iPad),
    ]

    /// The window size: turned for landscape, less the browser's toolbars if asked.
    func size(landscape: Bool, browserToolbars: Bool) -> (width: Int, height: Int) {
        let (w, h) = landscape ? (height, width) : (width, height)
        return (w, browserToolbars ? h - browser.heightLost(landscape: landscape) : h)
    }
}

/// The tray menu. Window size: "Free" (resizable, as normal) or a device size (the window
/// snaps to it and can't be resized), optionally turned to landscape. Going back to Free
/// restores the size (and maximized state) the window had before. "Browser toolbars" takes off
/// the height the device's browser covers, for the space a web page really gets.
///
/// Is Touch: whether the app runs as on a device used with a finger. "Auto" follows the window
/// size: on for a device, off for Free. The others hold whatever the size.
///
/// Created in debug builds; `JYNX_DEV_MENU=1` or `0` turns it on or off in any build.
/// `JYNX_DEVICE="iPhone SE"` (a preset's name, optionally followed by `,landscape` and/or
/// `,browser`) starts at that size.
@MainActor
final class DevMenu {
    private enum TouchMode: String, CaseIterable {
        case auto = "Auto", enabled = "Enabled", disabled = "Disabled"
    }

    private let window: OpaquePointer
    private let title: String
    private let tray: OpaquePointer
    private var freeEntry: OpaquePointer?
    private var deviceEntries: [OpaquePointer] = []
    private var landscapeEntry: OpaquePointer?
    private var browserEntry: OpaquePointer?
    private var touchEntries: [(mode: TouchMode, entry: OpaquePointer)] = []
    /// Kept alive while their entries exist (the C callbacks hold unretained pointers).
    private var actions: [MenuAction] = []

    /// nil: Free.
    private var device: Int?
    private var landscape = false
    private var browserToolbars = false
    private var touchMode = TouchMode.auto
    /// The window as it was when it last left Free.
    private var freeSize: (width: Int32, height: Int32)?
    private var freeMaximized = false

    /// Whether to make one: debug builds, unless `JYNX_DEV_MENU` says otherwise.
    static var isWanted: Bool {
        if let value = SDL_getenv("JYNX_DEV_MENU") { return String(cString: value) != "0" }
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// nil if the desktop has no tray (or no way for SDL to reach it).
    init?(window: OpaquePointer, title: String) {
        let icon = Self.makeIcon()
        defer { SDL_DestroySurface(icon) }
        guard let tray = SDL_CreateTray(icon, "\(title): developer menu") else {
            print("Jynx: no developer menu (\(String(cString: SDL_GetError())))")
            return nil
        }
        self.window = window
        self.title = title
        self.tray = tray
        build()
        startAtRequestedDevice()
    }

    private func startAtRequestedDevice() {
        guard let value = SDL_getenv("JYNX_DEVICE").map({ String(cString: $0) }), !value.isEmpty else { return }
        let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: " ") }
        guard let index = DeviceSize.presets.firstIndex(where: { $0.name.lowercased() == parts[0].lowercased() }) else {
            print("Jynx: JYNX_DEVICE: no device called '\(parts[0])' (try: \(DeviceSize.presets.map(\.name).joined(separator: ", ")))")
            return
        }
        let options = Set(parts.dropFirst().map { $0.lowercased() })
        landscape = options.contains("landscape")
        browserToolbars = options.contains("browser")
        select(index)
    }

    isolated deinit {
        SDL_DestroyTray(tray)
    }

    // MARK: Menu

    private func build() {
        let menu = SDL_CreateTrayMenu(tray)
        let sizeEntry = SDL_InsertTrayEntryAt(menu, -1, "Window size", UInt32(SDL_TRAYENTRY_SUBMENU))
        let sizes = SDL_CreateTraySubmenu(sizeEntry)

        freeEntry = addCheckbox(sizes, "Free") { $0.select(nil) }
        _ = SDL_InsertTrayEntryAt(sizes, -1, nil, UInt32(SDL_TRAYENTRY_BUTTON))  // separator
        for (i, size) in DeviceSize.presets.enumerated() {
            let entry = addCheckbox(sizes, "\(size.name)  \(size.width) × \(size.height)") { $0.select(i) }
            if let entry { deviceEntries.append(entry) }
        }
        _ = SDL_InsertTrayEntryAt(sizes, -1, nil, UInt32(SDL_TRAYENTRY_BUTTON))
        landscapeEntry = addCheckbox(sizes, "Landscape") { $0.setLandscape(!$0.landscape) }
        browserEntry = addCheckbox(sizes, "Browser toolbars (approximate)") { $0.setBrowserToolbars(!$0.browserToolbars) }

        let touchEntry = SDL_InsertTrayEntryAt(menu, -1, "Is Touch", UInt32(SDL_TRAYENTRY_SUBMENU))
        let touchModes = SDL_CreateTraySubmenu(touchEntry)
        for mode in TouchMode.allCases {
            let entry = addCheckbox(touchModes, mode.rawValue) { $0.setTouchMode(mode) }
            if let entry { touchEntries.append((mode, entry)) }
        }
        updateChecks()
    }

    private func addCheckbox(_ menu: OpaquePointer?, _ label: String, _ run: @escaping @MainActor (DevMenu) -> Void) -> OpaquePointer? {
        guard let entry = SDL_InsertTrayEntryAt(menu, -1, label, UInt32(SDL_TRAYENTRY_CHECKBOX)) else { return nil }
        let action = MenuAction { [weak self] in if let self { run(self) } }
        actions.append(action)
        SDL_SetTrayEntryCallback(entry, { userdata, _ in
            guard let userdata else { return }
            let action = Unmanaged<MenuAction>.fromOpaque(userdata).takeUnretainedValue()
            // Run on the main actor whichever thread the tray calls from; this also wakes the loop.
            Task { @MainActor in action.run() }
        }, Unmanaged.passUnretained(action).toOpaque())
        return entry
    }

    /// Each submenu acts like radio buttons: exactly one size and one touch mode are checked.
    private func updateChecks() {
        SDL_SetTrayEntryChecked(freeEntry, device == nil)
        for (i, entry) in deviceEntries.enumerated() { SDL_SetTrayEntryChecked(entry, device == i) }
        SDL_SetTrayEntryChecked(landscapeEntry, landscape)
        SDL_SetTrayEntryEnabled(landscapeEntry, device != nil)
        SDL_SetTrayEntryChecked(browserEntry, browserToolbars)
        SDL_SetTrayEntryEnabled(browserEntry, device != nil)
        for (mode, entry) in touchEntries { SDL_SetTrayEntryChecked(entry, mode == touchMode) }
    }

    // MARK: Touch

    private func setTouchMode(_ mode: TouchMode) {
        touchMode = mode
        applyTouch()
        updateChecks()
    }

    private func applyTouch() {
        OnScreenKeyboard.isLikely = switch touchMode {
        case .auto: device != nil  // every preset is a phone or tablet
        case .enabled: true
        case .disabled: false
        }
    }

    // MARK: Window

    private func select(_ index: Int?) {
        if index == nil, device == nil { updateChecks(); return }  // already free
        if device == nil { rememberFreeSize() }
        device = index
        if index == nil { landscape = false; browserToolbars = false }
        apply()
    }

    private func setBrowserToolbars(_ on: Bool) {
        guard device != nil else { updateChecks(); return }
        browserToolbars = on
        apply()
    }

    private func setLandscape(_ on: Bool) {
        guard device != nil else { updateChecks(); return }
        landscape = on
        apply()
    }

    private func rememberFreeSize() {
        let flags = SDL_GetWindowFlags(window)
        freeMaximized = flags & 0x80 != 0  // SDL_WINDOW_MAXIMIZED
        if freeMaximized {
            SDL_RestoreWindow(window)
            _ = SDL_SyncWindow(window)
        }
        var w: Int32 = 0, h: Int32 = 0
        SDL_GetWindowSize(window, &w, &h)
        freeSize = (w, h)
    }

    private func apply() {
        applyTouch()
        if let device {
            let size = DeviceSize.presets[device]
            let (w, h) = size.size(landscape: landscape, browserToolbars: browserToolbars)
            _ = SDL_SetWindowResizable(window, true)  // a fixed window may refuse a new size
            _ = SDL_SetWindowSize(window, Int32(w), Int32(h))
            _ = SDL_SyncWindow(window)
            _ = SDL_SetWindowResizable(window, false)
            _ = SDL_SetWindowTitle(window, "\(title) — \(size.name) \(w) × \(h)\(browserToolbars ? " in the browser" : "")")
        } else {
            _ = SDL_SetWindowResizable(window, true)
            if let freeSize { _ = SDL_SetWindowSize(window, freeSize.width, freeSize.height) }
            _ = SDL_SyncWindow(window)
            if freeMaximized { _ = SDL_MaximizeWindow(window) }
            _ = SDL_SetWindowTitle(window, title)
        }
        updateChecks()
    }

    /// A small rounded blue square with a white bar, for the tray.
    private static func makeIcon() -> UnsafeMutablePointer<SDL_Surface>? {
        guard let surface = SDL_CreateSurface(32, 32, SDL_PIXELFORMAT_ABGR8888) else { return nil }
        let blue = SDL_MapSurfaceRGBA(surface, 0x34, 0x78, 0xF6, 0xFF)
        let white = SDL_MapSurfaceRGBA(surface, 0xFF, 0xFF, 0xFF, 0xFF)
        var body = SDL_Rect(x: 2, y: 4, w: 28, h: 24)
        var top = SDL_Rect(x: 4, y: 2, w: 24, h: 28)
        var bar = SDL_Rect(x: 9, y: 9, w: 14, h: 4)
        _ = SDL_FillSurfaceRect(surface, &body, blue)
        _ = SDL_FillSurfaceRect(surface, &top, blue)
        _ = SDL_FillSurfaceRect(surface, &bar, white)
        return surface
    }
}

extension Substring {
    fileprivate func trimmingCharacters(in set: Character) -> String {
        String(drop(while: { $0 == set }).reversed().drop(while: { $0 == set }).reversed())
    }
}

/// A menu entry's action, reachable from a C callback.
private final class MenuAction: @unchecked Sendable {
    /// Only called on the main actor.
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
}
#endif
