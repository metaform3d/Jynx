import CSDL3
@testable import Jynx
import JynxCore
import Testing

@MainActor
struct SDLKeyTests {
    private func key(_ scancode: SDL_Scancode) -> Key { PlatformRunner.key(scancode: UInt32(scancode.rawValue)) }

    @Test func numpadDigits() {
        let scancodes = [SDL_SCANCODE_KP_0, SDL_SCANCODE_KP_1, SDL_SCANCODE_KP_2, SDL_SCANCODE_KP_3, SDL_SCANCODE_KP_4,
                         SDL_SCANCODE_KP_5, SDL_SCANCODE_KP_6, SDL_SCANCODE_KP_7, SDL_SCANCODE_KP_8, SDL_SCANCODE_KP_9]
        for (digit, scancode) in scancodes.enumerated() {
            #expect(key(scancode) == .numpad(digit))
        }
        #expect(Key.numpad(1).code == "Numpad1")
        #expect(key(SDL_SCANCODE_1) == .digit(1))
    }

    @Test func otherNumpadKeys() {
        #expect(key(SDL_SCANCODE_NUMLOCKCLEAR).code == "NumLock")
        #expect(key(SDL_SCANCODE_KP_DIVIDE).code == "NumpadDivide")
        #expect(key(SDL_SCANCODE_KP_MULTIPLY).code == "NumpadMultiply")
        #expect(key(SDL_SCANCODE_KP_MINUS).code == "NumpadSubtract")
        #expect(key(SDL_SCANCODE_KP_PLUS).code == "NumpadAdd")
        #expect(key(SDL_SCANCODE_KP_ENTER) == .numpadEnter)
        #expect(key(SDL_SCANCODE_KP_PERIOD).code == "NumpadDecimal")
        #expect(key(SDL_SCANCODE_KP_EQUALS).code == "NumpadEqual")
        #expect(key(SDL_SCANCODE_KP_COMMA).code == "NumpadComma")
    }
}
