import JynxCore
import Testing

// JSON's tests moved to CommonCore with it.
struct AppConfigTests {
    @Test func slug() {
        #expect(AppConfig.slug("Jynx UI") == "jynx-ui")
        #expect(AppConfig.slug("  My Game: 2!") == "my-game-2")
        #expect(AppConfig.slug("ÉÉ") == "jynx-app")
        #expect(AppConfig(title: "Sprites").id == "sprites")
        #expect(AppConfig(title: "Sprites", id: "com.example.sprites").id == "com.example.sprites")
    }
}
