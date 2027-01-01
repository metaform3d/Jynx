import JynxCore
@testable import JynxNet
import Testing

// What needs a server is in Tests/NetworkCheck, which runs in the browser too.

struct RequestTests {
    @Test func queryGoesBeforeTheFragment() {
        #expect(Request("http://a/b", query: ["q": "x y&z", "é": "+"]).url == "http://a/b?q=x%20y%26z&%C3%A9=%2B")
        #expect(Request("http://a/b?c=1#top", query: ["d": "2"]).url == "http://a/b?c=1&d=2#top")
        #expect(Request("http://a/b?", query: ["d": "2"]).url == "http://a/b?d=2")
        #expect(Request("http://a/b#top").url == "http://a/b#top")
    }

    @Test func bodiesReplaceTheContentType() throws {
        var request = Request(.post, "http://a", headers: ["content-type": "text/plain"])
        request.setForm(["a": "1", "b": "&"])
        #expect(request.headers == ["Content-Type": "application/x-www-form-urlencoded"])
        #expect(request.body == Array("a=1&b=%26".utf8))
        try request.setJSON(["a": 1])
        #expect(request.headers == ["Content-Type": "application/json"])
        #expect(request.body == Array(#"{"a":1}"#.utf8))
    }

    @Test(arguments: ["http://a", "HTTPS://a.b:81/c?d#e", "http://[::1]:80/"])
    func takes(url: String) throws { try Request(url).check() }

    @Test(arguments: ["", "a", "/a", "ftp://a", "file:///etc/passwd", "http:/a", "http://", "http:///a", "http://:80", "http://a b", "http://a/é", "http://a/\r\nb", "http://user:pass@a"])
    func refuses(url: String) {
        #expect(throws: NetworkError.invalidURL(url)) { try Request(url).check() }
    }

    @Test func headersCannotAddOthers() {
        for (name, value) in [("A", "b\r\nC: d"), ("A: b", "c"), ("", "a"), ("A", "é")] {
            #expect(throws: NetworkError.invalidHeader(name)) { try Request("http://a", headers: [name: value]).check() }
        }
    }
}

struct ResponseTests {
    @Test func readsHeadersAndJSON() throws {
        let response = Response(status: 201, headers: ["X-One": "1"], body: Array("[1, 2]".utf8))
        #expect(response.isOK)
        #expect(response.header("x-oNE") == "1")
        #expect(response.header("other") == nil)
        #expect(try response.json([Int].self) == [1, 2])
        #expect(!Response(status: 304).isOK)
    }
}

@MainActor @Suite(.serialized)
struct NetworkTests {
    final class Recorder: Transport {
        var requests: [Request] = []
        func send(_ request: Request) async throws -> Response {
            requests.append(request)
            return Response(status: 200)
        }
    }

    @Test func replacedTransportGetsOnlyGoodRequests() async throws {
        let recorder = Recorder(), old = Network.transport
        Network.transport = recorder
        defer { Network.transport = old }

        #expect(try await Network.send(Request("http://a")).status == 200)
        await #expect(throws: NetworkError.invalidURL("nowhere")) { try await Network.send(Request("nowhere")) }
        #expect(recorder.requests.map(\.url) == ["http://a"])

        var messages: [String] = []
        APIUsageErrors.handler = { messages.append($0) }
        defer { APIUsageErrors.handler = nil }
        _ = try await Network.send(Request(.get, "http://a", body: [1]))
        #expect(messages.count == 1)
        #expect(recorder.requests.last?.body == nil)
    }
}
