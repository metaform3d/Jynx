import JynxCore
import Testing

private struct Inner: Codable, Equatable {
    var name: String
    var tags: [String]
}

private enum Mode: String, Codable { case easy, hard }

private enum Shape: Codable, Equatable {
    case circle(radius: Double)
    case box(Int, Int)
    case none
}

private struct Everything: Codable, Equatable {
    var flag = true
    var int = -42
    var big: Int64 = 9_007_199_254_740_993  // more than a Double holds exactly
    var byte: UInt8 = 255
    var double = 0.1
    var float: Float = 1.5
    var text = "quote \" slash \\ newline \n tab \t é 🎲"
    var optional: Int? = nil
    var present: String? = "here"
    var mode = Mode.hard
    var inner = Inner(name: "a", tags: ["x", "y"])
    var list = [Inner(name: "b", tags: [])]
    var scores = ["ann": 3, "bob": 5]
    var byNumber = [7: "seven"]
    var shapes: [Shape] = [.circle(radius: 2), .box(1, 2), .none]
    var nested = [[1, 2], [], [3]]
}

@Suite struct JSONTests {
    @Test func roundTrip() throws {
        let value = Everything()
        for pretty in [false, true] {
            let text = try JSON.encode(value, pretty: pretty)
            #expect(try JSON.decode(Everything.self, from: text) == value)
        }
    }

    @Test func compactOutputIsSortedAndStable() throws {
        struct Point: Codable { var y = 2; var x = 1.0 }
        #expect(try JSON.encode(Point()) == #"{"x":1.0,"y":2}"#)
        #expect(try JSON.encode(["b": [true], "a": []]) == #"{"a":[],"b":[true]}"#)
    }

    @Test func prettyOutput() throws {
        #expect(try JSON.encode(["k": [1, 2]], pretty: true) == "{\n  \"k\": [\n    1,\n    2\n  ]\n}")
    }

    @Test func nilIsLeftOut() throws {
        struct Maybe: Codable { var a: Int? = nil; var b = 1 }
        #expect(try JSON.encode(Maybe()) == #"{"b":1}"#)
        #expect(try JSON.decode(Maybe.self, from: #"{"b":1}"#).a == nil)
        #expect(try JSON.decode(Maybe.self, from: #"{"a":null,"b":1}"#).a == nil)
    }

    @Test func topLevelValues() throws {
        #expect(try JSON.encode(3) == "3")
        #expect(try JSON.encode("hi") == "\"hi\"")
        #expect(try JSON.decode(Double.self, from: " 2.5e3 ") == 2500)
        #expect(try JSON.decode(Int.self, from: "4.0") == 4)  // whole numbers decode as integers
        #expect(try JSON.decode([Int?].self, from: "[1,null]") == [1, nil])
    }

    @Test func parsesEscapes() throws {
        #expect(try JSON.decode(String.self, from: #""\u00e9\ud83c\udfb2\/\b""#) == "é🎲/\u{8}")
        #expect(try JSON.encode("\u{1}") == #""\u0001""#)
    }

    @Test func parseErrors() {
        for bad in ["", "{", "[1,]", "{\"a\" 1}", "tru", "\"open", "01x", "1 2", "{1:2}", "\"\\ud800\""] {
            #expect(throws: JSONSyntaxError.self, "\(bad)") { try JSON.parse(bad) }
        }
    }

    @Test func typeErrors() {
        #expect(throws: DecodingError.self) { try JSON.decode(Int.self, from: "\"3\"") }
        #expect(throws: DecodingError.self) { try JSON.decode(UInt8.self, from: "300") }
        #expect(throws: DecodingError.self) { try JSON.decode(Int.self, from: "1.5") }
        #expect(throws: DecodingError.self) { try JSON.decode(Inner.self, from: #"{"name":"a"}"#) }
        #expect(throws: EncodingError.self) { try JSON.encode(Double.nan) }
    }

    @Test func slug() {
        #expect(AppConfig.slug("Jynx UI") == "jynx-ui")
        #expect(AppConfig.slug("  My Game: 2!") == "my-game-2")
        #expect(AppConfig.slug("ÉÉ") == "jynx-app")
        #expect(AppConfig(title: "Sprites").id == "sprites")
        #expect(AppConfig(title: "Sprites", id: "com.example.sprites").id == "com.example.sprites")
    }
}
