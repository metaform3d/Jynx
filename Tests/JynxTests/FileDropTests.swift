import Glibc
@testable import Jynx
import Testing

@MainActor
final class DropLayer: Layer, FileDropTarget {
    var placement: any LayerPlacement = FillPlacement()
    var droppableFiles: [FileType]
    var maxX = Double.infinity
    var log: [String] = []
    init(_ types: [FileType]) { droppableFiles = types }

    var drawing: DrawStrategy { .nothing }
    func canDropFiles(at drag: FileDrag) -> Bool { drag.x < maxX }
    func fileDragChanged(_ drag: FileDrag?) { log.append(drag.map { "over \(Int($0.x)),\(Int($0.y))" } ?? "gone") }
    func filesDropped(_ files: [DroppedFile], at drag: FileDrag) {
        log.append("dropped \(files.map(\.name).joined(separator: " ")) at \(Int(drag.x)),\(Int(drag.y))")
    }
    func filesRefused(_ files: [DroppedFile]) { log.append("refused \(files.map(\.name).joined(separator: " "))") }
}

@MainActor
@Suite struct FileDropTests {
    let router = LayerRouter()
    let below = DropLayer([.any])
    let above = DropLayer([.image])
    let tracker: FileDropTracker

    init() {
        router.appSize = Size(width: 600, height: 400)
        router.base = below
        above.placement = AnchoredPlacement(size: .fixed(width: 100, height: 100), offset: LayerOffset(x: 50, y: 0), scale: 2)
        router.add(above)
        tracker = FileDropTracker(router)
    }

    @Test func dragsAreFollowedInEachTargetsCoordinates() {
        #expect(tracker.move(FileDrag(x: 10, y: 10)))
        tracker.move(FileDrag(x: 60, y: 10))
        tracker.move(FileDrag(x: 60, y: 10))  // hasn't moved: not told again
        tracker.leave()
        tracker.leave()
        #expect(below.log == ["over 10,10", "gone"])
        #expect(above.log == ["over 20,20", "gone"])
    }

    @Test func dragsGoThroughWhereTheyAreRefused() {
        above.maxX = 100
        tracker.move(FileDrag(x: 60, y: 10))
        tracker.move(FileDrag(x: 140, y: 10))
        #expect(above.log == ["over 20,20", "gone"])
        #expect(below.log == ["over 140,10"])
    }

    @Test func knownTypesAreRefusedBeforeTheDrop() {
        tracker.move(FileDrag(x: 60, y: 10, mimeTypes: ["text/plain"]))
        #expect(above.log.isEmpty)
        tracker.move(FileDrag(x: 60, y: 10, mimeTypes: ["text/plain", "image/png"]))
        #expect(above.log == ["over 20,20"])
        below.droppableFiles = []
        #expect(!tracker.move(FileDrag(x: 10, y: 10)))
    }

    @Test func aDropIsSortedByName() {
        tracker.move(FileDrag(x: 60, y: 10))
        tracker.drop([DroppedFile(path: "/x/a.PNG"), DroppedFile(path: "/x/b.txt")], at: FileDrag(x: 61, y: 10))
        #expect(above.log == ["over 20,20", "over 22,20", "gone", "dropped a.PNG at 22,20", "refused b.txt"])
    }

    @Test func foldersAreRefused() {
        tracker.drop([DroppedFile(path: "/tmp/")], at: FileDrag(x: 10, y: 10))
        #expect(below.log == ["over 10,10", "gone", "refused tmp"])
    }

    @Test func aModalKeepsDragsFromWhatIsBelow() {
        let modal = EmptyLayer()
        router.pushModal(modal)
        #expect(!tracker.move(FileDrag(x: 10, y: 10)))
        router.popModal(modal)
        #expect(tracker.move(FileDrag(x: 10, y: 10)))
    }

    @Test func groupsPassDragsToTheirMembers() {
        let inner = DropLayer([.any])
        inner.placement = AnchoredPlacement(size: .fixed(width: 50, height: 50), pin: .bottomRight)
        let root = StubRoot()
        router.add(GroupLayer(frames: FrameScheduler(policy: .onDemand), context: nil, root: root, sublayers: [inner]))
        tracker.move(FileDrag(x: 295, y: 295))  // the group is 100 x 100 at (200, 200)
        #expect(inner.log == ["over 45,45"])
    }

    @Test func typesMatchNamesAndMIMETypes() {
        let archive = FileType(extensions: ["tar.gz"])
        #expect(archive.matches(name: "A.Tar.GZ"))
        #expect(!archive.matches(name: "a.gz"))
        #expect(!FileType.image.matches(name: "png"))
        #expect(FileType.any.matches(name: "Makefile"))
        #expect(archive.mightMatch(mimeType: "text/plain"))  // it doesn't say what it is called
        #expect(FileType.sound.mightMatch(mimeType: "audio/x-wav"))
        #expect(!FileType.sound.mightMatch(mimeType: "audiobook/x"))
        #expect(FileType.sound.mightMatch(mimeType: ""))
    }

    @Test func filesAreRead() async throws {
        var template = Array("/tmp/jynx-drop-XXXXXX".utf8CString)
        let descriptor = mkstemp(&template)
        let path = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        defer { unlink(path) }
        #expect(write(descriptor, "hello", 5) == 5)
        close(descriptor)
        let file = DroppedFile(path: path)
        #expect(file.size == 5)
        #expect(try await file.text() == "hello")
        await #expect(throws: FileDropError.self) { try await DroppedFile(path: "/tmp").data() }
        await #expect(throws: FileDropError.self) { try await DroppedFile(path: path + ".none").data() }
    }
}

@MainActor
private final class StubRoot: Layer {
    var placement: any LayerPlacement { AnchoredPlacement(size: .fixed(width: 100, height: 100), offset: LayerOffset(x: 200, y: 200)) }
    var drawing: DrawStrategy { .nothing }
}
