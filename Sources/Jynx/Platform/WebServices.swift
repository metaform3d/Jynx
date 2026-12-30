// What the connections to web services share: requests, scripts, and what a tab remembers.
#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit
import JynxGPU

@MainActor
enum WebServices {
    struct Response {
        var status: Int
        var text: String
    }

    static func object(_ properties: KeyValuePairs<String, any ConvertibleToJSValue>) -> JSObject {
        let object = JSObject.global.Object.function!.new()
        for (key, value) in properties { object[key] = value.jsValue }
        return object
    }

    /// Throws only if there was no answer at all.
    static func request(_ method: String, _ url: String, token: String, type: String? = nil, body: String? = nil) async throws -> Response {
        let headers = object(["Authorization": "Bearer \(token)"])
        if let type { headers["Content-Type"] = .string(type) }
        let options = object(["method": method, "headers": headers, "cache": "no-store"])
        if let body { options["body"] = .string(body) }
        do {
            let response = try await awaitThenable(JSObject.global.fetch!(url, options))
            let text = try await awaitThenable(response.text())
            return Response(status: Int(response.status.number ?? 0), text: text.string ?? "")
        } catch {
            throw UserStoreError.failed("no connection")
        }
    }

    static func escaped(_ text: String) -> String { JSObject.global.encodeURIComponent!(text).string ?? "" }

    /// Loads a script into the page, once.
    static func loadScript(_ url: String) async throws {
        if loaded.contains(url) { return }
        let isLoaded = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let document = JSObject.global.document
            let script = document.createElement("script")
            script.src = .string(url)
            script.async = .boolean(true)
            // Only one of them is ever called.
            script.onload = .object(JSOneshotClosure { _ in done.resume(returning: true); return .undefined })
            script.onerror = .object(JSOneshotClosure { _ in done.resume(returning: false); return .undefined })
            _ = document.head.appendChild(script)
        }
        guard isLoaded else { throw UserStoreError.failed("no connection") }
        loaded.insert(url)
    }
    private static var loaded: Set<String> = []

    /// Kept until the tab is closed, also when the page is loaded again. Nil removes it.
    static func remember(_ text: String?, as key: String) {
        guard let storage else { return }
        if let text { _ = try? storage.throwing.setItem!(key, text) } else { _ = try? storage.throwing.removeItem!(key) }
    }

    static func remembered(_ key: String) -> String? {
        (try? storage?.throwing.getItem!(key))?.string
    }

    /// Nil if the page may not use it: reading the property itself then throws.
    private static let storage: JSObject? = {
        guard let reflect = JSObject.global.Reflect.object else { return nil }
        return (try? reflect.throwing.get!(JSObject.global, "sessionStorage"))?.object
    }()
}
#endif
