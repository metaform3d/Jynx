// The window's icon: `icon.png` in the app's assets.
#if os(Linux)
import CSDL3
import Jynx2D

@MainActor
enum WindowIcon {
    /// Uses the first `icon.png` in `folders`. An app needn't have one.
    ///
    /// GNOME on Wayland has no way for a program to give its icon, so SDL's call fails there and
    /// the icon has to come from a .desktop file (`jynx install`). That is no fault of the app's, so nothing is said.
    static func set(on window: OpaquePointer, from folders: [String]) {
        for folder in folders {
            let path = folder + "/icon.png"
            guard let bytes = readFile(path) else { continue }
            do {
                let image = try Image.decode(bytes)
                withSurface(of: image) { _ = SDL_SetWindowIcon(window, $0) }
            } catch {
                print("Jynx: \(path): \(error)")
            }
            return
        }
    }

    /// `image` as an SDL surface, which is only valid inside `body`.
    static func withSurface(of image: Image, _ body: (UnsafeMutablePointer<SDL_Surface>?) -> Void) {
        var pixels = image.rgba
        pixels.withUnsafeMutableBytes { buffer in
            // ABGR8888 is R, G, B, A in memory on little-endian machines.
            let surface = SDL_CreateSurfaceFrom(Int32(image.width), Int32(image.height), SDL_PIXELFORMAT_ABGR8888,
                                                buffer.baseAddress, Int32(image.width * 4))
            defer { SDL_DestroySurface(surface) }
            body(surface)
        }
    }
}
#endif
