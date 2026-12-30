#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit

func jsObject(_ properties: KeyValuePairs<String, any ConvertibleToJSValue>) -> JSObject {
    let object = JSObject.global.Object.function!.new()
    for (key, value) in properties { object[key] = value.jsValue }
    return object
}

func jsArray<T: ConvertibleToJSValue>(_ items: [T]) -> JSObject {
    let array = JSObject.global.Array.function!.new()
    for (i, item) in items.enumerated() { array[i] = item.jsValue }
    return array
}

/// Lets JavaScriptKit's non-Sendable values cross into JSPromise.value's nonisolated context.
/// Safe here: browser WebAssembly runs on the page's single main thread, so nothing races.
struct SingleThreaded<T>: @unchecked Sendable {
    let value: T
}

/// Waits for a JS promise. A value that isn't a promise is returned as is.
package func awaitPromise(_ value: JSValue) async throws -> JSValue {
    guard let promise = value.object.flatMap(JSPromise.init) else { return value }
    return try await resolve(SingleThreaded(value: promise)).value
}

/// The same on the main actor, also for a promise from a library that has its own kind.
@MainActor
package func awaitThenable(_ value: JSValue) async throws -> JSValue {
    guard let promise = JSObject.global.Promise.function!.resolve!(value).object.flatMap(JSPromise.init) else { return value }
    return try await resolve(SingleThreaded(value: promise)).value
}

private func resolve(_ promise: SingleThreaded<JSPromise>) async throws -> SingleThreaded<JSValue> {
    SingleThreaded(value: try await promise.value.value)
}
#endif
