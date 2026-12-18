// JSON text <-> Codable values, without Foundation.

/// A parsed JSON value. Integers without a fraction or exponent are kept exact as `.int`.
public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

public struct JSONSyntaxError: Error, CustomStringConvertible, Sendable {
    public let message: String
    /// Byte offset into the UTF-8 text.
    public let offset: Int
    public var description: String { "JSON syntax error at byte \(offset): \(message)" }
}

/// Encodes and decodes `Codable` values as JSON text. Object keys are written sorted, so the
/// same value always gives the same text.
public enum JSON {
    public static func encode<T: Encodable>(_ value: T, pretty: Bool = false) throws -> String {
        try write(encodeValue(value), pretty: pretty)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        try decode(type, from: parse(text))
    }

    public static func encodeValue<T: Encodable>(_ value: T) throws -> JSONValue {
        let ref = EncodedRef()
        try value.encode(to: JSONValueEncoder(ref: ref, codingPath: []))
        return ref.json
    }

    public static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        try T(from: JSONValueDecoder(value: value, codingPath: []))
    }

    public static func parse(_ text: String) throws -> JSONValue {
        var parser = JSONParser(bytes: Array(text.utf8))
        parser.skipSpace()
        let value = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.index == parser.bytes.count else { throw parser.error("unexpected text after the value") }
        return value
    }

    public static func write(_ value: JSONValue, pretty: Bool = false) throws -> String {
        var out = ""
        try JSONWriter(pretty: pretty).write(value, into: &out, indent: 0)
        return out
    }
}

// MARK: - Writing

private struct JSONWriter {
    let pretty: Bool

    func write(_ value: JSONValue, into out: inout String, indent: Int) throws {
        switch value {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .int(let i): out += String(i)
        case .double(let d):
            guard d.isFinite else {
                throw EncodingError.invalidValue(d, .init(codingPath: [], debugDescription: "JSON has no \(d)"))
            }
            // Swift prints the shortest text that reads back as the same Double ("0.1", "1e-05").
            out += "\(d)"
        case .string(let s): writeString(s, into: &out)
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "["
            for (n, item) in items.enumerated() {
                if n > 0 { out += "," }
                newline(&out, indent + 1)
                try write(item, into: &out, indent: indent + 1)
            }
            newline(&out, indent)
            out += "]"
        case .object(let members):
            if members.isEmpty { out += "{}"; return }
            out += "{"
            for (n, key) in members.keys.sorted().enumerated() {
                if n > 0 { out += "," }
                newline(&out, indent + 1)
                writeString(key, into: &out)
                out += pretty ? ": " : ":"
                try write(members[key]!, into: &out, indent: indent + 1)
            }
            newline(&out, indent)
            out += "}"
        }
    }

    private func newline(_ out: inout String, _ indent: Int) {
        guard pretty else { return }
        out += "\n"
        out += String(repeating: "  ", count: indent)
    }

    private func writeString(_ s: String, into out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }
}

// MARK: - Parsing

private struct JSONParser {
    let bytes: [UInt8]
    var index = 0

    func error(_ message: String) -> JSONSyntaxError { JSONSyntaxError(message: message, offset: index) }

    mutating func skipSpace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    mutating func value(depth: Int) throws -> JSONValue {
        guard depth < 512 else { throw error("nested too deeply") }
        guard index < bytes.count else { throw error("unexpected end of text") }
        switch bytes[index] {
        case UInt8(ascii: "{"): return try object(depth: depth)
        case UInt8(ascii: "["): return try array(depth: depth)
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"): try literal("true"); return .bool(true)
        case UInt8(ascii: "f"): try literal("false"); return .bool(false)
        case UInt8(ascii: "n"): try literal("null"); return .null
        default: return try number()
        }
    }

    private mutating func literal(_ word: String) throws {
        for byte in word.utf8 {
            guard index < bytes.count, bytes[index] == byte else { throw error("expected \(word)") }
            index += 1
        }
    }

    private mutating func expect(_ char: Unicode.Scalar) throws {
        skipSpace()
        guard index < bytes.count, bytes[index] == UInt8(ascii: char) else { throw error("expected \"\(char)\"") }
        index += 1
    }

    /// True (and consumed) if the next non-space byte is `char`.
    private mutating func take(_ char: Unicode.Scalar) -> Bool {
        skipSpace()
        if index < bytes.count, bytes[index] == UInt8(ascii: char) { index += 1; return true }
        return false
    }

    private mutating func object(depth: Int) throws -> JSONValue {
        index += 1
        var members: [String: JSONValue] = [:]
        if take("}") { return .object(members) }
        repeat {
            skipSpace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw error("expected a key") }
            let key = try string()
            try expect(":")
            skipSpace()
            members[key] = try value(depth: depth + 1)
        } while take(",")
        try expect("}")
        return .object(members)
    }

    private mutating func array(depth: Int) throws -> JSONValue {
        index += 1
        var items: [JSONValue] = []
        if take("]") { return .array(items) }
        repeat {
            skipSpace()
            items.append(try value(depth: depth + 1))
        } while take(",")
        try expect("]")
        return .array(items)
    }

    private mutating func string() throws -> String {
        index += 1  // opening quote
        var out: [UInt8] = []
        while true {
            guard index < bytes.count else { throw error("unterminated string") }
            let byte = bytes[index]
            index += 1
            switch byte {
            case UInt8(ascii: "\""):
                return String(decoding: out, as: UTF8.self)
            case UInt8(ascii: "\\"):
                guard index < bytes.count else { throw error("unterminated string") }
                let escape = bytes[index]
                index += 1
                switch escape {
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(escape)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "u"):
                    var code = try hex4()
                    if (0xD800..<0xDC00).contains(code) {
                        // A high surrogate: the low half must follow as another \u escape.
                        guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u")
                        else { throw error("unpaired surrogate") }
                        index += 2
                        let low = try hex4()
                        guard (0xDC00..<0xE000).contains(low) else { throw error("unpaired surrogate") }
                        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                    }
                    guard let scalar = Unicode.Scalar(code) else { throw error("invalid \\u escape") }
                    out.append(contentsOf: Array(String(Character(scalar)).utf8))
                default:
                    throw error("invalid escape")
                }
            default:
                guard byte >= 0x20 else { throw error("control character in string") }
                out.append(byte)
            }
        }
    }

    private mutating func hex4() throws -> UInt32 {
        guard index + 4 <= bytes.count,
              let code = UInt32(String(decoding: bytes[index..<index + 4], as: UTF8.self), radix: 16)
        else { throw error("invalid \\u escape") }
        index += 4
        return code
    }

    private mutating func number() throws -> JSONValue {
        let start = index
        var isInteger = true
        if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
        let digitsStart = index
        while index < bytes.count {
            let byte = bytes[index]
            if byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") {
            } else if byte == UInt8(ascii: ".") || byte == UInt8(ascii: "e") || byte == UInt8(ascii: "E")
                        || ((byte == UInt8(ascii: "+") || byte == UInt8(ascii: "-")) && !isInteger) {
                isInteger = false
            } else {
                break
            }
            index += 1
        }
        guard index > digitsStart else { index = start; throw error("unexpected character") }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        if isInteger, let int = Int64(text) { return .int(int) }
        guard let double = Double(text), double.isFinite else { index = start; throw error("invalid number") }
        return .double(double)
    }
}

// MARK: - Encoder

/// What one encoder or container writes into: a single value, an array or an object.
private final class EncodedRef {
    var single: JSONValue?
    var array: [EncodedRef]?
    var object: [String: EncodedRef]?

    var json: JSONValue {
        if let object { return .object(object.mapValues(\.json)) }
        if let array { return .array(array.map(\.json)) }
        return single ?? .object([:])
    }
}

private struct JSONValueEncoder: Encoder {
    let ref: EncodedRef
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        if ref.object == nil { ref.object = [:] }
        return KeyedEncodingContainer(KeyedEncoder<Key>(ref: ref, codingPath: codingPath))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        if ref.array == nil { ref.array = [] }
        return UnkeyedEncoder(ref: ref, codingPath: codingPath)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        SingleEncoder(ref: ref, codingPath: codingPath)
    }
}

private func encodeNested<T: Encodable>(_ value: T, path: [any CodingKey]) throws -> EncodedRef {
    let ref = EncodedRef()
    try value.encode(to: JSONValueEncoder(ref: ref, codingPath: path))
    return ref
}

private func leaf(_ value: JSONValue) -> EncodedRef {
    let ref = EncodedRef()
    ref.single = value
    return ref
}

private func number<T: BinaryInteger>(_ value: T) -> JSONValue {
    if let int = Int64(exactly: value) { return .int(int) }
    return .double(Double(value))
}

private struct KeyedEncoder<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let ref: EncodedRef
    let codingPath: [any CodingKey]

    private func put(_ value: JSONValue, _ key: Key) { ref.object![key.stringValue] = leaf(value) }

    mutating func encodeNil(forKey key: Key) throws { put(.null, key) }
    mutating func encode(_ value: Bool, forKey key: Key) throws { put(.bool(value), key) }
    mutating func encode(_ value: String, forKey key: Key) throws { put(.string(value), key) }
    mutating func encode(_ value: Double, forKey key: Key) throws { put(.double(value), key) }
    mutating func encode(_ value: Float, forKey key: Key) throws { put(.double(Double(value)), key) }
    mutating func encode(_ value: Int, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: Int8, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: Int16, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: Int32, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: Int64, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: UInt, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: UInt8, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: UInt16, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: UInt32, forKey key: Key) throws { put(number(value), key) }
    mutating func encode(_ value: UInt64, forKey key: Key) throws { put(number(value), key) }
    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        ref.object![key.stringValue] = try encodeNested(value, path: codingPath + [key])
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        let child = EncodedRef()
        child.object = [:]
        ref.object![key.stringValue] = child
        return KeyedEncodingContainer(KeyedEncoder<NestedKey>(ref: child, codingPath: codingPath + [key]))
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        let child = EncodedRef()
        child.array = []
        ref.object![key.stringValue] = child
        return UnkeyedEncoder(ref: child, codingPath: codingPath + [key])
    }

    mutating func superEncoder() -> any Encoder { superEncoder(named: "super") }
    mutating func superEncoder(forKey key: Key) -> any Encoder { superEncoder(named: key.stringValue) }

    private func superEncoder(named name: String) -> any Encoder {
        let child = EncodedRef()
        ref.object![name] = child
        return JSONValueEncoder(ref: child, codingPath: codingPath + [JSONKey(name)])
    }
}

private struct UnkeyedEncoder: UnkeyedEncodingContainer {
    let ref: EncodedRef
    let codingPath: [any CodingKey]
    var count: Int { ref.array!.count }

    private func put(_ value: JSONValue) { ref.array!.append(leaf(value)) }
    private var nextPath: [any CodingKey] { codingPath + [JSONKey(index: count)] }

    mutating func encodeNil() throws { put(.null) }
    mutating func encode(_ value: Bool) throws { put(.bool(value)) }
    mutating func encode(_ value: String) throws { put(.string(value)) }
    mutating func encode(_ value: Double) throws { put(.double(value)) }
    mutating func encode(_ value: Float) throws { put(.double(Double(value))) }
    mutating func encode(_ value: Int) throws { put(number(value)) }
    mutating func encode(_ value: Int8) throws { put(number(value)) }
    mutating func encode(_ value: Int16) throws { put(number(value)) }
    mutating func encode(_ value: Int32) throws { put(number(value)) }
    mutating func encode(_ value: Int64) throws { put(number(value)) }
    mutating func encode(_ value: UInt) throws { put(number(value)) }
    mutating func encode(_ value: UInt8) throws { put(number(value)) }
    mutating func encode(_ value: UInt16) throws { put(number(value)) }
    mutating func encode(_ value: UInt32) throws { put(number(value)) }
    mutating func encode(_ value: UInt64) throws { put(number(value)) }
    mutating func encode<T: Encodable>(_ value: T) throws {
        ref.array!.append(try encodeNested(value, path: nextPath))
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        let child = EncodedRef()
        child.object = [:]
        let path = nextPath
        ref.array!.append(child)
        return KeyedEncodingContainer(KeyedEncoder<NestedKey>(ref: child, codingPath: path))
    }

    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
        let child = EncodedRef()
        child.array = []
        let path = nextPath
        ref.array!.append(child)
        return UnkeyedEncoder(ref: child, codingPath: path)
    }

    mutating func superEncoder() -> any Encoder {
        let child = EncodedRef()
        let path = nextPath
        ref.array!.append(child)
        return JSONValueEncoder(ref: child, codingPath: path)
    }
}

private struct SingleEncoder: SingleValueEncodingContainer {
    let ref: EncodedRef
    let codingPath: [any CodingKey]

    mutating func encodeNil() throws { ref.single = .null }
    mutating func encode(_ value: Bool) throws { ref.single = .bool(value) }
    mutating func encode(_ value: String) throws { ref.single = .string(value) }
    mutating func encode(_ value: Double) throws { ref.single = .double(value) }
    mutating func encode(_ value: Float) throws { ref.single = .double(Double(value)) }
    mutating func encode(_ value: Int) throws { ref.single = number(value) }
    mutating func encode(_ value: Int8) throws { ref.single = number(value) }
    mutating func encode(_ value: Int16) throws { ref.single = number(value) }
    mutating func encode(_ value: Int32) throws { ref.single = number(value) }
    mutating func encode(_ value: Int64) throws { ref.single = number(value) }
    mutating func encode(_ value: UInt) throws { ref.single = number(value) }
    mutating func encode(_ value: UInt8) throws { ref.single = number(value) }
    mutating func encode(_ value: UInt16) throws { ref.single = number(value) }
    mutating func encode(_ value: UInt32) throws { ref.single = number(value) }
    mutating func encode(_ value: UInt64) throws { ref.single = number(value) }
    mutating func encode<T: Encodable>(_ value: T) throws {
        try value.encode(to: JSONValueEncoder(ref: ref, codingPath: codingPath))
    }
}

private struct JSONKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init(_ string: String) { stringValue = string; intValue = nil }
    init(index: Int) { stringValue = "Index \(index)"; intValue = index }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { self.init(index: intValue) }
}

// MARK: - Decoder

private struct JSONValueDecoder: Decoder {
    let value: JSONValue
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .object(let members) = value else { throw mismatch([String: Any].self, value, codingPath) }
        return KeyedDecodingContainer(KeyedDecoder<Key>(members: members, codingPath: codingPath))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .array(let items) = value else { throw mismatch([Any].self, value, codingPath) }
        return UnkeyedDecoder(items: items, codingPath: codingPath)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        SingleDecoder(value: value, codingPath: codingPath)
    }
}

private func mismatch(_ type: Any.Type, _ value: JSONValue, _ path: [any CodingKey]) -> DecodingError {
    let found: String
    switch value {
    case .null: found = "null"
    case .bool: found = "a boolean"
    case .int, .double: found = "a number"
    case .string: found = "a string"
    case .array: found = "an array"
    case .object: found = "an object"
    }
    return .typeMismatch(type, .init(codingPath: path, debugDescription: "Expected \(type), found \(found)"))
}

/// Decodes a primitive from a JSON value; other types decode through their `init(from:)`.
private func unbox<T: Decodable>(_ type: T.Type, _ value: JSONValue, _ path: [any CodingKey]) throws -> T {
    func integer<I: FixedWidthInteger>(_: I.Type) throws -> I {
        switch value {
        case .int(let i): if let result = I(exactly: i) { return result }
        case .double(let d): if let result = I(exactly: d) { return result }
        default: break
        }
        throw mismatch(I.self, value, path)
    }
    func double() throws -> Double {
        switch value {
        case .double(let d): return d
        case .int(let i): return Double(i)
        default: throw mismatch(T.self, value, path)
        }
    }
    switch type {
    case is Bool.Type:
        guard case .bool(let b) = value else { throw mismatch(Bool.self, value, path) }
        return b as! T
    case is String.Type:
        guard case .string(let s) = value else { throw mismatch(String.self, value, path) }
        return s as! T
    case is Double.Type: return try double() as! T
    case is Float.Type: return Float(try double()) as! T
    case is Int.Type: return try integer(Int.self) as! T
    case is Int8.Type: return try integer(Int8.self) as! T
    case is Int16.Type: return try integer(Int16.self) as! T
    case is Int32.Type: return try integer(Int32.self) as! T
    case is Int64.Type: return try integer(Int64.self) as! T
    case is UInt.Type: return try integer(UInt.self) as! T
    case is UInt8.Type: return try integer(UInt8.self) as! T
    case is UInt16.Type: return try integer(UInt16.self) as! T
    case is UInt32.Type: return try integer(UInt32.self) as! T
    case is UInt64.Type: return try integer(UInt64.self) as! T
    default: return try T(from: JSONValueDecoder(value: value, codingPath: path))
    }
}

private struct KeyedDecoder<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let members: [String: JSONValue]
    let codingPath: [any CodingKey]

    var allKeys: [Key] { members.keys.compactMap { Key(stringValue: $0) } }
    func contains(_ key: Key) -> Bool { members[key.stringValue] != nil }

    private func member(_ key: Key) throws -> JSONValue {
        guard let value = members[key.stringValue] else {
            throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "No value for \"\(key.stringValue)\""))
        }
        return value
    }

    func decodeNil(forKey key: Key) throws -> Bool { try member(key) == .null }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try decode(type, key) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try decode(type, key) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try decode(type, key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try decode(type, key) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try decode(type, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try decode(type, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try decode(type, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try decode(type, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try decode(type, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try decode(type, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try decode(type, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try decode(type, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try decode(type, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try decode(type, key) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try decode(type, key) }

    private func decode<T: Decodable>(_ type: T.Type, _ key: Key) throws -> T {
        try unbox(type, try member(key), codingPath + [key])
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
        try JSONValueDecoder(value: try member(key), codingPath: codingPath + [key]).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try JSONValueDecoder(value: try member(key), codingPath: codingPath + [key]).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
        JSONValueDecoder(value: members["super"] ?? .null, codingPath: codingPath + [JSONKey("super")])
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        JSONValueDecoder(value: members[key.stringValue] ?? .null, codingPath: codingPath + [key])
    }
}

private struct UnkeyedDecoder: UnkeyedDecodingContainer {
    let items: [JSONValue]
    let codingPath: [any CodingKey]
    var currentIndex = 0

    init(items: [JSONValue], codingPath: [any CodingKey]) {
        self.items = items; self.codingPath = codingPath
    }

    var count: Int? { items.count }
    var isAtEnd: Bool { currentIndex >= items.count }
    private var path: [any CodingKey] { codingPath + [JSONKey(index: currentIndex)] }

    private mutating func next<T>(_ type: T.Type) throws -> JSONValue {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(type, .init(codingPath: path, debugDescription: "No more items"))
        }
        defer { currentIndex += 1 }
        return items[currentIndex]
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd, items[currentIndex] == .null else { return false }
        currentIndex += 1
        return true
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try decode(type, ()) }
    mutating func decode(_ type: String.Type) throws -> String { try decode(type, ()) }
    mutating func decode(_ type: Double.Type) throws -> Double { try decode(type, ()) }
    mutating func decode(_ type: Float.Type) throws -> Float { try decode(type, ()) }
    mutating func decode(_ type: Int.Type) throws -> Int { try decode(type, ()) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try decode(type, ()) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try decode(type, ()) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try decode(type, ()) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try decode(type, ()) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try decode(type, ()) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try decode(type, ()) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try decode(type, ()) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try decode(type, ()) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try decode(type, ()) }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try decode(type, ()) }

    private mutating func decode<T: Decodable>(_ type: T.Type, _: Void) throws -> T {
        let itemPath = path
        return try unbox(type, try next(type), itemPath)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        let itemPath = path
        return try JSONValueDecoder(value: try next([String: Any].self), codingPath: itemPath).container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        let itemPath = path
        return try JSONValueDecoder(value: try next([Any].self), codingPath: itemPath).unkeyedContainer()
    }

    mutating func superDecoder() throws -> any Decoder {
        let itemPath = path
        return JSONValueDecoder(value: try next(Any.self), codingPath: itemPath)
    }
}

private struct SingleDecoder: SingleValueDecodingContainer {
    let value: JSONValue
    let codingPath: [any CodingKey]

    func decodeNil() -> Bool { value == .null }
    func decode(_ type: Bool.Type) throws -> Bool { try unbox(type, value, codingPath) }
    func decode(_ type: String.Type) throws -> String { try unbox(type, value, codingPath) }
    func decode(_ type: Double.Type) throws -> Double { try unbox(type, value, codingPath) }
    func decode(_ type: Float.Type) throws -> Float { try unbox(type, value, codingPath) }
    func decode(_ type: Int.Type) throws -> Int { try unbox(type, value, codingPath) }
    func decode(_ type: Int8.Type) throws -> Int8 { try unbox(type, value, codingPath) }
    func decode(_ type: Int16.Type) throws -> Int16 { try unbox(type, value, codingPath) }
    func decode(_ type: Int32.Type) throws -> Int32 { try unbox(type, value, codingPath) }
    func decode(_ type: Int64.Type) throws -> Int64 { try unbox(type, value, codingPath) }
    func decode(_ type: UInt.Type) throws -> UInt { try unbox(type, value, codingPath) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try unbox(type, value, codingPath) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try unbox(type, value, codingPath) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try unbox(type, value, codingPath) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try unbox(type, value, codingPath) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try unbox(type, value, codingPath) }
}
