import Jynx2D
import JynxCore
import JynxGPU
#if os(WASI)
import JavaScriptEventLoop
import JavaScriptKit
#endif

/// An app or layer that files can be dropped on, from a file manager or another program. Add it to
/// the `App` (or `AppContent`) type, or to a `Layer`:
///
///     extension Viewer: FileDropTarget {
///         var droppableFiles: [FileType] { [.image] }
///
///         func filesDropped(_ files: [DroppedFile], at drag: FileDrag) {
///             Task { model.picture = try? await files[0].image(context.gpu) }
///         }
///     }
///
/// A drag goes to the top layer under it (as for the pointer) that takes such files there, or to
/// the app if none does. Layers that aren't targets, or say no, let it through to what's below,
/// except that a modal layer keeps it from everything under it.
///
/// What is known before the drop depends on the platform: see `FileDrag.mimeTypes`.
@MainActor
public protocol FileDropTarget {
    /// The files it takes. The others in a drop go to `filesRefused`.
    var droppableFiles: [FileType] { get }

    /// Whether files can be dropped at this place, in the receiver's own coordinates. Asked as the
    /// drag moves, and again at the drop. The default is anywhere.
    func canDropFiles(at drag: FileDrag) -> Bool

    /// Files that could be dropped here are being dragged over the receiver: show where they would
    /// go. Called again as they move, and with nil when they leave, are dropped, or are where
    /// `canDropFiles` says no. Change `@Observable` state that drawing reads, or request a frame.
    /// The default does nothing.
    mutating func fileDragChanged(_ drag: FileDrag?)

    /// Files were dropped here: at least one, all of them `droppableFiles`. Their contents haven't
    /// been read yet: do that in a `Task`, with `DroppedFile.data()` and the like.
    mutating func filesDropped(_ files: [DroppedFile], at drag: FileDrag)

    /// Files were dropped here that aren't `droppableFiles`, or are folders. Say so to the user: natively
    /// nothing could tell them before the drop. Comes after `filesDropped`, if that is called too.
    /// The default does nothing.
    mutating func filesRefused(_ files: [DroppedFile])
}

extension FileDropTarget {
    public func canDropFiles(at drag: FileDrag) -> Bool { true }
    public mutating func fileDragChanged(_ drag: FileDrag?) {}
    public mutating func filesRefused(_ files: [DroppedFile]) {}

    /// Whether it might take what is being dragged, as far as that is known.
    func mightTake(_ drag: FileDrag) -> Bool {
        let types = droppableFiles
        if let dragged = drag.mimeTypes, !dragged.contains(where: { mime in types.contains { $0.mightMatch(mimeType: mime) } }) {
            return false
        }
        return !types.isEmpty && canDropFiles(at: drag)
    }

    mutating func receive(_ files: [DroppedFile], at drag: FileDrag) {
        let types = droppableFiles
        func isTaken(_ file: DroppedFile) -> Bool { !file.isFolder && types.contains { $0.matches(name: file.name) } }
        let taken = files.filter(isTaken), refused = files.filter { !isTaken($0) }
        if !taken.isEmpty { filesDropped(taken, at: drag) }
        if !refused.isEmpty { filesRefused(refused) }
    }
}

/// A kind of file, told by the end of its name.
public struct FileType: Hashable, Sendable {
    /// Without the dot: "png", "tar.gz". Case doesn't matter. None: any file.
    public var extensions: [String]
    /// What a browser may call it while it is being dragged, when its name isn't known yet:
    /// "image/png", or "image/*". Only used to refuse other files before they are dropped, so if in
    /// doubt leave it empty: then nothing is refused early. Systems disagree about many types.
    public var mimeTypes: [String]

    public init(extensions: [String], mimeTypes: [String] = []) {
        self.extensions = extensions.map { $0.lowercased() }
        self.mimeTypes = mimeTypes
    }

    /// The images Jynx can read: PNG and JPEG.
    public static let image = FileType(extensions: ["png", "jpg", "jpeg"], mimeTypes: ["image/png", "image/jpeg"])
    /// The sounds Jynx can play everywhere: WAV and Ogg Vorbis.
    public static let sound = FileType(extensions: ["wav", "ogg"], mimeTypes: ["audio/*", "video/ogg", "application/ogg"])
    /// Plain text and Markdown.
    public static let text = FileType(extensions: ["txt", "md"], mimeTypes: ["text/*"])
    public static let json = FileType(extensions: ["json"], mimeTypes: ["application/json", "text/*"])
    /// Any file, but not a folder.
    public static let any = FileType(extensions: [])

    /// Whether a file of this name is one.
    public func matches(name: String) -> Bool {
        let name = name.lowercased()
        return extensions.isEmpty || extensions.contains { name.hasSuffix("." + $0) }
    }

    /// Whether a file that the browser says has this type could be one.
    func mightMatch(mimeType: String) -> Bool {
        // The last two are what browsers say when they don't know.
        if extensions.isEmpty || mimeTypes.isEmpty || ["", "application/octet-stream", "application/x-moz-file"].contains(mimeType) {
            return true
        }
        return mimeTypes.contains { $0.hasSuffix("/*") ? mimeType.hasPrefix($0.dropLast()) : mimeType == $0 }
    }
}

/// Files being dragged over the app, or just dropped on it.
public struct FileDrag: Equatable, Sendable {
    /// Where, in the receiver's own coordinates (as for `PointerEvent`).
    public var x: Double
    public var y: Double
    /// The type of each file ("" if the browser doesn't know it), as far as known before the drop.
    /// Nil when nothing is known, not even how many there are: always natively, and in some browsers.
    /// File names are never known before the drop.
    public var mimeTypes: [String]?

    public init(x: Double, y: Double, mimeTypes: [String]? = nil) {
        self.x = x; self.y = y; self.mimeTypes = mimeTypes
    }

    /// From the pixels of whatever holds a layer to the layer's coordinates.
    func toLocal(_ geometry: LayerGeometry) -> FileDrag {
        let p = geometry.toLocal(x: x, y: y)
        return FileDrag(x: p.x, y: p.y, mimeTypes: mimeTypes)
    }
}

/// A file dropped on the app. It can be read at any time after the drop, until the app ends.
@MainActor
public struct DroppedFile {
    /// Without its folder.
    public let name: String
    /// In bytes, as it was when dropped.
    public let size: Int
    /// Folders are always refused.
    public let isFolder: Bool
    /// Where it is. Nil in the browser, which doesn't tell.
    public let path: String?

    #if os(WASI)
    /// A JavaScript `File`.
    private let file: JSObject

    init(_ file: JSObject, isFolder: Bool) {
        self.file = file
        name = file.name.string ?? ""
        size = Int(file.size.number ?? 0)
        self.isFolder = isFolder
        path = nil
    }
    #else
    init(path: String) {
        self.path = path
        let end = path.lastIndex { $0 != "/" }.map { path[...$0] } ?? ""
        name = String(end.lastIndex(of: "/").map { end[end.index(after: $0)...] } ?? end)
        var info = stat()
        let isThere = stat(path, &info) == 0
        size = isThere ? Int(info.st_size) : 0
        isFolder = isThere && info.st_mode & S_IFMT == S_IFDIR
    }
    #endif

    /// The file's bytes, all in memory. Look at `size` first if it could be huge.
    public func data() async throws -> [UInt8] {
        #if os(WASI)
        do {
            return bytes(ofBuffer: try await awaitPromise(file.arrayBuffer!()))
        } catch let error as JSException {
            throw FileDropError.unreadable(name, "\(error.thrownValue)")
        }
        #else
        guard let path, let bytes = await readInBackground(path) else {
            throw FileDropError.unreadable(name, "it can't be opened")
        }
        return bytes
        #endif
    }

    /// The file as text, in UTF-8.
    public func text() async throws -> String {
        String(decoding: try await data(), as: UTF8.self)
    }

    /// A PNG or JPEG file as a texture for `Canvas.drawImage` or a `Sprite`.
    public func image(_ gpu: GPUContext) async throws -> GPUTexture {
        let bytes = try await data()
        do {
            return gpu.makeImage(try Image.decode(bytes), label: name)
        } catch {
            throw FileDropError.unreadable(name, "\(error)")
        }
    }

    /// A sound file, decoded, for `context.audio.play` or a `SoundPlayer`.
    public func sound() async throws -> Sound {
        let bytes = try await data()
        do {
            return try await Sound.decode(bytes, name: name)
        } catch {
            throw FileDropError.unreadable(name, "\(error)")
        }
    }
}

public enum FileDropError: Error, CustomStringConvertible {
    /// Couldn't be read or decoded: the file's name, and why.
    case unreadable(String, String)

    public var description: String {
        switch self {
        case let .unreadable(name, reason): "'\(name)': \(reason)"
        }
    }
}

#if !os(WASI)
/// Not on the main actor, so that a big file doesn't hold up drawing.
@concurrent
private func readInBackground(_ path: String) async -> [UInt8]? { readFile(path) }
#endif

// MARK: Routing

/// A target that takes a drag, found among the layers.
@MainActor
package struct FileDropSite {
    /// Which target it is.
    let id: ObjectIdentifier
    /// The drag in the target's coordinates.
    let drag: FileDrag
    /// Runs a call on the target (an app is a value, which has to be put back after).
    let use: (@MainActor (inout any FileDropTarget) -> Void) -> Void

    /// `layer`, or a target in it, if one takes `drag` (in the pixels of what holds the layer).
    package static func find(in layer: any Layer, for drag: FileDrag, _ geometry: LayerGeometry) -> FileDropSite? {
        if let relay = layer as? any FileDropRelay { return relay.fileDropSite(for: drag, in: geometry) }
        guard let target = layer as? any FileDropTarget else { return nil }
        let local = drag.toLocal(geometry)
        guard target.mightTake(local) else { return nil }
        return FileDropSite(id: ObjectIdentifier(layer), drag: local) { body in
            var target = target
            body(&target)
        }
    }
}

/// A layer that stands for others, and finds the target among them.
@MainActor
package protocol FileDropRelay: Layer {
    /// `drag` is in the same pixels as `geometry.rect`.
    func fileDropSite(for drag: FileDrag, in geometry: LayerGeometry) -> FileDropSite?
}

/// Follows a drag over the window, telling the targets it comes over. The platform's run loop drives it.
@MainActor
final class FileDropTracker {
    private let router: LayerStack
    private var current: FileDropSite?

    init(_ router: LayerStack) { self.router = router }

    /// The files are here now, in the window's pixels. Returns whether they can be dropped.
    @discardableResult
    func move(_ drag: FileDrag) -> Bool {
        let found = router.fileDropSite(for: drag)
        let old = current
        current = found
        if let old, old.id != found?.id { old.use { $0.fileDragChanged(nil) } }
        if let found, found.id != old?.id || found.drag != old?.drag { found.use { $0.fileDragChanged(found.drag) } }
        return found != nil
    }

    /// The files left the window, or the drag was given up.
    func leave() {
        guard let old = current else { return }
        current = nil
        old.use { $0.fileDragChanged(nil) }
    }

    func drop(_ files: [DroppedFile], at drag: FileDrag) {
        move(drag)
        let target = current
        leave()
        guard let target, !files.isEmpty else { return }
        target.use { $0.receive(files, at: target.drag) }
    }
}
