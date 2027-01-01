// Requests in the browser, with `fetch`.
#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit
import JynxCore

struct FetchTransport: Transport {
    func send(_ request: Request) async throws -> Response {
        // `fetch` doesn't tell a bad address from a failed connection.
        do { _ = try JSObject.global.URL.function!.throws.new(request.url) } catch { throw NetworkError.invalidURL(request.url) }

        let controller = Unchecked(value: JSObject.global.AbortController.function!.new())
        var timedOut = false
        let timer = request.timeout.map { seconds in
            Task { @MainActor in
                try await Task.sleep(for: .seconds(max(0, seconds)))
                timedOut = true
                _ = controller.value.abort!()
            }
        }
        defer { timer?.cancel() }

        return try await withTaskCancellationHandler {
            do {
                return try await fetch(request, signal: controller.value.signal)
            } catch let error as JSException {
                try Task.checkCancellation()
                throw timedOut ? NetworkError.timedOut : .unreachable("\(error.thrownValue)")
            }
        } onCancel: {
            _ = controller.value.abort!()
        }
    }

    private func fetch(_ request: Request, signal: JSValue) async throws -> Response {
        let headers = JSObject.global.Object.function!.new()
        for (name, value) in request.headers { headers[name] = value.jsValue }
        let options = JSObject.global.Object.function!.new()
        options.method = request.method.rawValue.jsValue
        options.headers = headers.jsValue
        options.signal = signal
        options.credentials = "omit"
        options.cache = "no-store"
        if let body = request.body { options.body = JSTypedArray<UInt8>(body).jsValue }

        let response = try await wait(for: JSObject.global.fetch!(request.url, options))
        var received: [String: String] = [:]
        let pairs = JSObject.global.Array.function!.from!(response.headers.entries())
        for index in 0 ..< Int(pairs.length.number ?? 0) {
            if let name = pairs[index][0].string, let value = pairs[index][1].string { received[name] = value }
        }
        return Response(status: Int(response.status.number ?? 0), headers: received,
                        body: try await body(of: response, limit: request.maxResponseSize))
    }

    /// Reads it in pieces, to stop as soon as it gets too large.
    private func body(of response: JSValue, limit: Int) async throws -> [UInt8] {
        guard response.body.object != nil else { return [] }  // after HEAD, or a 204
        let reader = response.body.getReader()
        var body: [UInt8] = []
        while true {
            let piece = try await wait(for: reader.read())
            if piece.done.boolean == true { return body }
            guard let object = piece.value.object else { continue }
            let bytes = JSTypedArray<UInt8>(unsafelyWrapping: object)
            guard bytes.lengthInBytes <= limit - body.count else {
                // Nobody waits for this one, so its failure would be reported as an error of the page.
                _ = try? await wait(for: reader.cancel())
                throw NetworkError.tooLarge(limit: limit)
            }
            bytes.withUnsafeBytes { body.append(contentsOf: $0) }
        }
    }
}

/// Browser WebAssembly runs on the page's single thread, so these values can't race.
private struct Unchecked<T>: @unchecked Sendable { let value: T }

/// Waits for a JS promise. (JynxGPU has the same, but this module doesn't need a GPU.)
@MainActor
private func wait(for value: JSValue) async throws -> JSValue {
    guard let promise = value.object.flatMap(JSPromise.init) else { return value }
    return try await resolve(Unchecked(value: promise)).value
}

private func resolve(_ promise: Unchecked<JSPromise>) async throws -> Unchecked<JSValue> {
    Unchecked(value: try await promise.value.value)
}
#endif
