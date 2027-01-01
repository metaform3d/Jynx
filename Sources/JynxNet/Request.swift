import JynxCore

/// What to ask a server for. `Network.send` sends it.
///
///     var request = Request(.post, "https://example.com/scores", query: ["game": "swp"])
///     request.headers["Authorization"] = "Bearer \(token)"
///     try request.setJSON(score)
public struct Request: Sendable {
    public enum Method: String, Sendable {
        case get = "GET", head = "HEAD", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE"
    }

    public var method: Method
    /// Starts with http:// or https://, and is all ASCII: anything else in it has to be
    /// percent-encoded, which `query` in `init` does.
    public var url: String
    /// Browsers ignore some of these, such as `User-Agent` and `Cookie`.
    public var headers: [String: String]
    /// Not for `.get` and `.head`, which can't have one.
    public var body: [UInt8]?
    /// The longest that the whole request may take, in seconds. Nil for no limit.
    public var timeout: Double?
    /// The longest body to accept, in bytes, after unpacking.
    public var maxResponseSize: Int

    /// `query` is added to the end of the URL's own, percent-encoded.
    public init(_ method: Method, _ url: String, query: KeyValuePairs<String, String> = [:],
                headers: [String: String] = [:], body: [UInt8]? = nil,
                timeout: Double? = 30, maxResponseSize: Int = 64 << 20) {
        self.method = method
        self.url = Self.adding(query, to: url)
        self.headers = headers
        self.body = body
        self.timeout = timeout
        self.maxResponseSize = maxResponseSize
    }

    /// Asks for what is at an address: a `.get`.
    public init(_ url: String, query: KeyValuePairs<String, String> = [:], headers: [String: String] = [:],
                timeout: Double? = 30, maxResponseSize: Int = 64 << 20) {
        self.init(.get, url, query: query, headers: headers, timeout: timeout, maxResponseSize: maxResponseSize)
    }

    /// Makes the body JSON, and the `Content-Type` to match.
    public mutating func setJSON(_ value: some Encodable) throws {
        setBody(try JSON.encode(value), type: "application/json")
    }

    /// Makes the body a form like those of web pages, and the `Content-Type` to match.
    public mutating func setForm(_ fields: KeyValuePairs<String, String>) {
        setBody(Self.encode(fields), type: "application/x-www-form-urlencoded")
    }

    private mutating func setBody(_ text: String, type: String) {
        for name in headers.keys where name.lowercased() == "content-type" { headers[name] = nil }
        headers["Content-Type"] = type
        body = Array(text.utf8)
    }
}

// MARK: - Encoding and checking

extension Request {
    private static func adding(_ query: KeyValuePairs<String, String>, to url: String) -> String {
        guard !query.isEmpty else { return url }
        let end = url.firstIndex(of: "#") ?? url.endIndex
        let base = url[..<end]
        let separator = !base.contains("?") ? "?" : base.last == "?" || base.last == "&" ? "" : "&"
        return base + separator + encode(query) + url[end...]
    }

    /// "name=value&name=value", percent-encoded.
    static func encode(_ fields: KeyValuePairs<String, String>) -> String {
        fields.map { "\(percentEncoded($0.key))=\(percentEncoded($0.value))" }.joined(separator: "&")
    }

    /// Everything but letters, digits and -._~ becomes %XX.
    private static func percentEncoded(_ text: String) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
                out.append(byte)
            default:
                out += [UInt8(ascii: "%"), hex[Int(byte >> 4)], hex[Int(byte & 15)]]
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Throws if it can't be sent. The platforms would each refuse, or repair, different things.
    func check() throws(NetworkError) {
        guard Self.isValid(url: url) else { throw .invalidURL(url) }
        for (name, value) in headers {
            // A line break would start another header.
            guard !name.isEmpty, name.utf8.allSatisfy(Self.isHeaderName),
                  value.utf8.allSatisfy({ (0x20...0x7E).contains($0) || $0 == 0x09 }) else { throw .invalidHeader(name) }
        }
    }

    private static func isValid(url: String) -> Bool {
        guard url.utf8.allSatisfy({ (0x21...0x7E).contains($0) }), let colon = url.firstIndex(of: ":"),
              ["http", "https"].contains(url[..<colon].lowercased()), url[colon...].hasPrefix("://") else { return false }
        let host = url[colon...].dropFirst(3).prefix { !"/?#".contains($0) }
        // Browsers don't take a user name and password there.
        return !host.isEmpty && host.first != ":" && !host.contains("@")
    }

    private static func isHeaderName(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"): true
        default: "!#$%&'*+-.^_`|~".utf8.contains(byte)
        }
    }
}
