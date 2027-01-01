import JynxCore

/// What a server answered, whether or not it did as asked: see `isOK`.
public struct Response: Sendable {
    public let status: Int
    public let body: [UInt8]
    /// By name in lower case. Values of one that came more than once are joined with ", ".
    private let headers: [String: String]

    /// For a `Transport` of your own.
    public init(status: Int, headers: [String: String] = [:], body: [UInt8] = []) {
        self.status = status
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }) { "\($0), \($1)" }
        self.body = body
    }

    /// Whether the status is one for success, 200 to 299.
    public var isOK: Bool { (200...299).contains(status) }

    /// The body as UTF-8. Whatever isn't becomes U+FFFD.
    public var text: String { String(decoding: body, as: UTF8.self) }

    /// A header, by its name in any letter case. In a browser, those of another site are missing unless it
    /// lists them in `Access-Control-Expose-Headers` (a few, like `Content-Type`, are always there).
    public func header(_ name: String) -> String? { headers[name.lowercased()] }

    /// Decodes a body of JSON. Look at `isOK` first: errors often have another shape.
    public func json<T: Decodable>(_ type: T.Type = T.self) throws -> T {
        try JSON.decode(type, from: text)
    }
}
