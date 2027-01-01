// Checks JynxNet against the server of Scripts/check-network, which builds and runs this natively and in
// a browser, where every address here is on another site than the page.
import JynxCore
import JynxNet
#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit
#endif

@main
struct NetworkCheck {
    #if os(WASI)
    static func main() {
        JavaScriptEventLoop.installGlobalExecutor()
        func parameter(_ name: String) -> String {
            let query = JSObject.global.URLSearchParams.function!.new(JSObject.global.location.search)
            return query.get!(name).string ?? ""
        }
        let checks = Checks(server: parameter("server"), other: parameter("other"), closed: parameter("closed"))
        Task { @MainActor in await checks.run() }
    }
    #else
    static func main() async {
        let arguments = CommandLine.arguments
        guard arguments.count == 4 else { return print("Run Scripts/check-network instead") }
        await Checks(server: arguments[1], other: arguments[2], closed: arguments[3]).run()
    }
    #endif
}

struct Failed: Error, CustomStringConvertible {
    let description: String
}

/// What the server says it got.
struct Echo: Decodable {
    var method: String
    var query: String
    var headers: [String: String]
    var size: Int
    /// The first part of the body.
    var body: String
}

@MainActor
final class Checks {
    /// The server, another one with the same pages, and an address where nothing listens.
    let server, other, closed: String
    private var report: [String] = []

    init(server: String, other: String, closed: String) {
        self.server = server; self.other = other; self.closed = closed
    }

    func run() async {
        await check("status, headers, text") {
            let found = try await Network.send(Request("\(server)/hello"))
            try expect(found.status, 200); try expect(found.text, "hello é"); try expect(found.header("X-TEST"), "yes")
            let missing = try await Network.send(Request("\(server)/missing"))
            try expect(missing.status, 404); try expect(missing.text, "no such page"); try expect(missing.isOK, false)
        }
        await check("query and request headers") {
            let echo = try await echo(Request("\(server)/echo?a=1", query: ["b": "x y&"], headers: ["X-Test": "some value", "X-Empty": ""]))
            try expect(echo.method, "GET"); try expect(echo.query, "a=1&b=x%20y%26")
            try expect(echo.headers["x-test"], "some value"); try expect(echo.headers["x-empty"], "")
        }
        await check("methods with a body") {
            for method in [Request.Method.post, .put, .patch, .delete] {
                let echo = try await echo(Request(method, "\(server)/echo", body: Array("body".utf8)))
                try expect(echo.method, method.rawValue); try expect(echo.body, "body")
                try expect(echo.headers["content-type"], nil)
            }
        }
        await check("methods without a body") {
            for method in [Request.Method.post, .put, .patch, .delete] {
                let echo = try await echo(Request(method, "\(server)/echo"))
                try expect(echo.method, method.rawValue); try expect(echo.size, 0)
            }
        }
        await check("HEAD") {
            let response = try await Network.send(Request(.head, "\(server)/hello"))
            try expect(response.status, 200); try expect(response.body, []); try expect(response.header("x-test"), "yes")
        }
        await check("no content") {
            let response = try await Network.send(Request("\(server)/nothing"))
            try expect(response.status, 204); try expect(response.body, [])
        }
        await check("form and JSON") {
            var request = Request(.post, "\(server)/echo")
            request.setForm(["a": "1 2", "b": "é"])
            var echo = try await echo(request)
            try expect(echo.body, "a=1%202&b=%C3%A9"); try expect(echo.headers["content-type"], "application/x-www-form-urlencoded")
            try request.setJSON(["a": [1, 2]])
            echo = try await self.echo(request)
            try expect(echo.body, #"{"a":[1,2]}"#); try expect(echo.headers["content-type"], "application/json")
        }
        await check("large bodies") {
            let bytes = (0 ..< 5_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) }
            let response = try await Network.send(Request(.post, "\(server)/mirror", body: bytes))
            try expect(response.body.count, bytes.count); try expect(response.body == bytes, true)
        }
        await check("unpacks gzip") {
            try expect(try await Network.send(Request("\(server)/gzip?size=100000")).body.count, 100_000)
        }
        await check("redirects change the method as they should") {
            let cases: [(Request.Method, Int, String, Int)] = [
                (.get, 302, "GET", 0), (.post, 301, "GET", 0), (.post, 302, "GET", 0), (.post, 303, "GET", 0), (.post, 307, "POST", 4),
                (.post, 308, "POST", 4), (.put, 302, "PUT", 4), (.put, 303, "GET", 0), (.delete, 307, "DELETE", 4),
                (.patch, 301, "PATCH", 4), (.delete, 302, "DELETE", 0), (.delete, 303, "GET", 0),
            ]
            for (method, status, result, size) in cases {
                let body: [UInt8]? = method == .get || method == .delete && status != 307 ? nil : Array("body".utf8)
                let echo = try await echo(Request(method, "\(server)/redirect?status=\(status)&to=/echo", body: body))
                try expect("\(method) \(status) \(echo.method) \(echo.size)", "\(method) \(status) \(result) \(size)")
            }
        }
        await check("gives up on endless redirects") {
            try await expectUnreachable(Request("\(server)/redirect?status=302&to=/loop"))
        }
        await check("keeps Authorization from other sites") {
            let request = Request("\(server)/redirect?status=302&to=/echo", headers: ["Authorization": "secret"])
            try expect(try await echo(request).headers["authorization"], "secret")
            var away = request
            away.url = "\(server)/redirect?status=302&to=\(other)/echo"
            try expect(try await echo(away).headers["authorization"], nil)
        }
        await check("no cookies, no cache") {
            _ = try await Network.send(Request("\(server)/cookie"))
            try expect(try await echo(Request("\(server)/echo")).headers["cookie"], nil)
            let first = try await Network.send(Request("\(server)/count")).text, second = try await Network.send(Request("\(server)/count")).text
            try expect(first != second, true)
        }
        await check("timeout before the answer, and during it") {
            for page in ["slow", "trickle"] {
                let time = try await ContinuousClock().measure {
                    try await expect(NetworkError.timedOut, from: Request("\(server)/\(page)", timeout: 0.4))
                }
                try expect(time > .seconds(0.35) && time < .seconds(2), true)
            }
            try expect(try await Network.send(Request("\(server)/hello", timeout: nil)).status, 200)
        }
        await check("cancelling") {
            for delay in [0, 1, 300] {
                let request = Request("\(server)/slow")
                let task = Task { try await Network.send(request) }
                if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                task.cancel()
                let time = try await ContinuousClock().measure {
                    do { _ = try await task.value; throw Failed(description: "it finished") } catch is CancellationError {}
                }
                try expect(time < .seconds(1), true)
            }
        }
        await check("size limit") {
            try expect(try await Network.send(Request("\(server)/bytes?size=1000", maxResponseSize: 1000)).body.count, 1000)
            for page in ["bytes?size=1001", "gzip?size=1001", "trickle"] {
                let limit = page == "trickle" ? 2 : 1000
                try await expect(NetworkError.tooLarge(limit: limit), from: Request("\(server)/\(page)", maxResponseSize: limit))
            }
        }
        await check("no connection, a broken one, no such port") {
            try await expectUnreachable(Request(closed))
            try await expectUnreachable(Request("\(server)/broken"))
            try await expect(NetworkError.invalidURL("http://localhost:99999/"), from: Request("http://localhost:99999/"))
        }
        await check("many at once") {
            let tasks = (0 ..< 60).map { index in
                let request = Request("\(server)/echo", query: ["n": "\(index)"])
                return Task { try await self.echo(request).query }
            }
            for (index, task) in tasks.enumerated() { try expect(try await task.value, "n=\(index)") }
        }
        await check("only browsers mind CORS") {
            let request = Request("\(server)/private")
            #if os(WASI)
            try await expectUnreachable(request)
            #else
            try expect(try await Network.send(request).text, "private")
            #endif
        }
        #if !os(WASI)
        // Natively the process now ends in the middle of this one.
        let left = Request("\(server)/slow")
        Task { _ = try? await Network.send(left) }
        try? await Task.sleep(for: .milliseconds(100))
        #endif
        _ = try? await Network.send(Request(.post, "\(server)/report", body: Array(report.joined(separator: "\n").utf8)))
    }

    private func check(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            report.append("ok    \(name)")
        } catch {
            report.append("FAIL  \(name): \(error)")
        }
    }

    private func echo(_ request: Request) async throws -> Echo { try await Network.send(request).json() }

    private func expect<T: Equatable>(_ value: T, _ expected: T) throws {
        if value != expected { throw Failed(description: "got \(value) instead of \(expected)") }
    }

    private func expect(_ expected: NetworkError, from request: Request) async throws {
        do {
            let response = try await Network.send(request)
            throw Failed(description: "got status \(response.status) instead of \(expected)")
        } catch let error as NetworkError { try expect(error, expected) }
    }

    private func expectUnreachable(_ request: Request) async throws {
        do {
            let response = try await Network.send(request)
            throw Failed(description: "got status \(response.status) from \(request.url)")
        } catch NetworkError.unreachable {}
    }
}
