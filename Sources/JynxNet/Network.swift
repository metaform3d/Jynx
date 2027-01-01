import JynxCore

/// Sends requests to web servers.
///
///     let response = try await Network.send(Request("https://example.com/scores.json"))
///     guard response.isOK else { ... }
///     model.scores = try response.json()
///
/// Redirects are followed, compressed bodies unpacked, and nothing is kept from one request to
/// the next: there are no cookies and no cache.
///
/// In a browser, a page can only read answers from its own site, and from those that allow it (CORS). A
/// request that works natively can fail there with `NetworkError.unreachable`.
@MainActor
public enum Network {
    /// Returns what the server answers, also if that is an error such as 404. Throws a
    /// `NetworkError` if there is no whole answer, or `CancellationError` if the task is cancelled,
    /// which stops the request.
    public static func send(_ request: Request) async throws -> Response {
        try Task.checkCancellation()
        try request.check()
        var request = request
        if request.body != nil, request.method == .get || request.method == .head {
            clientAPIUsageError("a \(request.method.rawValue) request can't have a body: use .post, or another method")
            request.body = nil
        }
        return try await transport.send(request)
    }

    /// What does the sending. Replace it in tests, to answer without a network.
    public static var transport: any Transport = {
        #if os(WASI)
        FetchTransport()
        #else
        CurlTransport()
        #endif
    }()
}

/// A way to send requests.
@MainActor
public protocol Transport {
    /// See `Network.send`, which has checked the request.
    func send(_ request: Request) async throws -> Response
}

/// Why there is no answer.
public enum NetworkError: Error, Equatable, CustomStringConvertible {
    /// Not an http or https address, or one with something in it that should be percent-encoded.
    case invalidURL(String)
    /// The name or value of the header with this name has characters that it can't.
    case invalidHeader(String)
    /// The connection failed, or broke off. Browsers don't say why, or that the server just doesn't
    /// allow the page to read its answer.
    case unreachable(String)
    case timedOut
    /// The body is longer than the request's `maxResponseSize`.
    case tooLarge(limit: Int)

    public var description: String {
        switch self {
        case let .invalidURL(url): "'\(url)' is not a valid web address"
        case let .invalidHeader(name): "the header '\(name)' has characters that aren't allowed"
        case let .unreachable(reason): "no answer from the server: \(reason)"
        case .timedOut: "the server took too long to answer"
        case let .tooLarge(limit): "the answer is larger than \(limit) bytes"
        }
    }
}
