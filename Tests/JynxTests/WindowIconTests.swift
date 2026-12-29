import CSDL3
import Jynx2D
@testable import Jynx
import JynxCore
import Testing

@MainActor
struct WindowIconTests {
    @Test func surfaceKeepsColoursAndTransparency() {
        let image = Image(width: 2, height: 1, rgba: [255, 128, 0, 255, 1, 2, 3, 4])
        WindowIcon.withSurface(of: image) { surface in
            var r: UInt8 = 0, g: UInt8 = 0, b: UInt8 = 0, a: UInt8 = 0
            #expect(SDL_ReadSurfacePixel(surface, 0, 0, &r, &g, &b, &a))
            #expect([r, g, b, a] == [255, 128, 0, 255])
            #expect(SDL_ReadSurfacePixel(surface, 1, 0, &r, &g, &b, &a))
            #expect([r, g, b, a] == [1, 2, 3, 4])
        }
    }

    @Test func iconIsLookedForNextToTheConfig() {
        let folders = Assets.nativeLocations(sourceFile: AppConfig(title: "Test").sourceFile)
        #expect(folders.last?.hasSuffix("/Tests/JynxTests/Assets") == true)
    }
}
