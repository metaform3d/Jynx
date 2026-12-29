import Jynx2D
import JynxCore
import JynxGPU
#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit
#endif

/// Files an app loads while it runs: images as textures, sounds, or any file's bytes.
///
/// Put them in an `Assets` folder next to the app's source file (and exclude it from the
/// target in Package.swift: `exclude: ["Assets"]`), then load them by their path in it:
///
///     init(context: AppContext) {
///         let assets = Assets(context)
///         Task { model.sheet = try await assets.image("ball-sheet.png") }
///     }
///
/// Where files are found:
/// - Natively: `$JYNX_ASSETS` if set, else an `assets` folder next to the executable (where
///   a shipped build keeps them), else the `Assets` folder next to the source file that made
///   this `Assets` (so `swift run` works with no setup).
/// - In the browser: `assets/` next to the page. `jynx web` copies the product's
///   `Assets` folder there.
///
/// Loading is asynchronous because the browser only fetches files that way.
@MainActor
public struct Assets {
    public let gpu: GPUContext
    /// Where the files are looked for, in order (natively), or the URL prefix (in the browser).
    public let locations: [String]

    /// `folder` is the assets folder's name next to `sourceFile`: leave both out to use the
    /// `Assets` folder beside the calling file.
    public init(_ context: AppContext, folder: String = "Assets", sourceFile: String = #filePath) {
        gpu = context.gpu
        #if os(WASI)
        locations = ["assets/"]
        #else
        locations = Self.nativeLocations(folder: folder, sourceFile: sourceFile)
        #endif
    }

    #if !os(WASI)
    /// The folders to look in, in order.
    static func nativeLocations(folder: String = "Assets", sourceFile: String) -> [String] {
        var locations: [String] = []
        if let override = getenv("JYNX_ASSETS") { locations.append(String(cString: override)) }
        if let exe = executableDirectory() { locations.append(exe + "/assets") }
        locations.append(directory(of: sourceFile) + "/" + folder)
        return locations
    }
    #endif

    /// A PNG or JPEG file as a texture for `Canvas.drawImage` or a `Sprite`.
    public func image(_ name: String) async throws -> GPUTexture {
        let bytes = try await data(name)
        do {
            return gpu.makeImage(try Image.decode(bytes), label: name)
        } catch {
            throw AssetError.unreadable(name, "\(error)")
        }
    }

    /// A PNG or JPEG file as a texture, with its alpha kept on the CPU for a `Sprite`'s `mask`
    /// (so `contains` and `SpriteLayer.sprite(atX:y:)` skip transparent pixels).
    public func maskedImage(_ name: String) async throws -> (texture: GPUTexture, mask: AlphaMask) {
        let bytes = try await data(name)
        let image: Image
        do { image = try Image.decode(bytes) } catch { throw AssetError.unreadable(name, "\(error)") }
        return (gpu.makeImage(image, label: name), AlphaMask(image))
    }

    /// A sound file, decoded, for `context.audio.play` or a `SoundPlayer`. WAV or Ogg Vorbis
    /// plays everywhere; in the browser also MP3 and AAC (see `Sound`).
    public func sound(_ name: String) async throws -> Sound {
        let bytes = try await data(name)
        do {
            return try await Sound.decode(bytes, name: name)
        } catch {
            throw AssetError.unreadable(name, "\(error)")
        }
    }

    /// A file's bytes.
    public func data(_ name: String) async throws -> [UInt8] {
        #if os(WASI)
        return try await fetchBytes(locations[0] + name, name: name)
        #else
        var tried: [String] = []
        for location in locations {
            let path = location + "/" + name
            if let bytes = readFile(path) { return bytes }
            tried.append(path)
        }
        throw AssetError.notFound(name, tried: tried)
        #endif
    }
}

public enum AssetError: Error, CustomStringConvertible {
    /// No file of that name in any of the places tried.
    case notFound(String, tried: [String])
    /// Found, but couldn't be fetched or decoded.
    case unreadable(String, String)

    public var description: String {
        switch self {
        case let .notFound(name, tried): "asset '\(name)' not found (looked at \(tried.joined(separator: ", ")))"
        case let .unreadable(name, reason): "asset '\(name)': \(reason)"
        }
    }
}

#if os(WASI)
@MainActor
private func fetchBytes(_ url: String, name: String) async throws -> [UInt8] {
    do {
        let response = try await awaitPromise(JSObject.global.fetch!(url))
        guard response.ok.boolean == true else {
            if response.status.number == 404 { throw AssetError.notFound(name, tried: [url]) }
            throw AssetError.unreadable(name, "HTTP \(Int(response.status.number ?? 0)) for \(url)")
        }
        let buffer = try await awaitPromise(response.arrayBuffer())
        return bytes(ofBuffer: buffer)
    } catch let error as JSException {
        throw AssetError.unreadable(name, "\(error.thrownValue)")
    }
}

/// A copy of a JavaScript `ArrayBuffer`.
func bytes(ofBuffer buffer: JSValue) -> [UInt8] {
    let array = JSTypedArray<UInt8>(unsafelyWrapping: JSObject.global.Uint8Array.function!.new(buffer))
    return array.withUnsafeBytes { Array($0) }
}
#else
/// The whole file, or nil if it can't be opened or isn't an ordinary file (a folder can be opened,
/// and claims an absurd size).
func readFile(_ path: String) -> [UInt8]? {
    var info = stat()
    guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
    guard let file = fopen(path, "rb") else { return nil }
    defer { fclose(file) }
    guard fseek(file, 0, SEEK_END) == 0 else { return nil }
    let size = ftell(file)
    guard size >= 0, fseek(file, 0, SEEK_SET) == 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: size)
    let read = bytes.withUnsafeMutableBytes { fread($0.baseAddress, 1, size, file) }
    return read == size ? bytes : nil
}

private func directory(of path: String) -> String {
    guard let slash = path.lastIndex(of: "/") else { return "." }
    return String(path[..<slash])
}

/// The folder holding the running executable (Linux), or nil.
private func executableDirectory() -> String? {
    var buffer = [CChar](repeating: 0, count: 4096)
    let length = readlink("/proc/self/exe", &buffer, buffer.count - 1)
    guard length > 0 else { return nil }
    return directory(of: String(decoding: buffer[..<length].map { UInt8(bitPattern: $0) }, as: UTF8.self))
}
#endif
