import Jynx

@MainActor
public struct Stretch {
    /// Degree of elasticity. Zero is non-stretchy. 
    /// Highest non-zero rank takes all the slack
    public let rank: Int
    /// The count of units of slack that this element will absorb
    /// Zero here is also non-stretchy
    public let count: Int

    var isFixed: Bool { rank == 0 || count == 0 }

    static nonisolated let fixed = Stretch(rank: 0, count: 0)

    static nonisolated func canStretch(_ ok: Bool) -> Stretch {
        ok ? .init(rank: 1, count: 1) : .fixed
    }
}

/// Stretch amounts in two directions
@MainActor
public struct Stretch2D {
    public let x: Stretch
    public let y: Stretch

    static nonisolated let fixed = Stretch2D(x: .fixed, y: .fixed)
}

extension Array where Element == Stretch {
    var subCounts: (maxRank: Int, counts: [Int])? {
        guard let maxRank = map(\.rank).max() else { return nil }
        let counts = map { $0.rank == maxRank ? $0.count : 0 }
        return (maxRank, counts)
    }

    var canStretch: [Bool] {
        guard let subs = subCounts else { return [] }
        return subs.counts.map { subs.maxRank > 0 && $0 > 0 }
    }

    var unified: Stretch? {
        guard let subs = subCounts else { return nil }
        return .init(rank: subs.maxRank, count: subs.counts.reduce(0, +))
    }

    func distribute(slack: Double) -> [Double] {
        guard let subs = subCounts else { return [] }
        let total = subs.counts.reduce(0, +)
        guard subs.maxRank > 0, total > 0 else { return map { _ in 0 } }
        return subs.counts.map { slack * Double($0) / Double(total) }
    }
}

extension Array where Element == Stretch2D {
    var canStretch: [Stretch2D] {
        let w = map(\.x).canStretch
        let h = map(\.y).canStretch
        return zip(w, h).map { .init(x: .canStretch($0), y: .canStretch($1)) }
    }
}

/// An element in a layout tree is both a composition of sub-elements, and a 
/// sub-element itself in some parent composition. It has to service both roles
@MainActor
public protocol LayoutLogic {
    /// Degree of stretch for this layout
    func stretch(children: [Stretch2D]) -> Stretch2D
    /// Get the minimum size for this layout given the minimum sizes of the child layouts
    func minSize(children: [Size]) -> Size
    /// Given a region and the child info, compute the child rects
    func children(fitting rect: Rect, this: Layout.BaseInfo, children: [Layout.BaseInfo]) -> [Rect]
    /// The implementation of this composition, if any
    func layer(context: AppContext, fitting rect: Rect, children: [Size]) -> any Layer?
}

/// Layout engine holds the tree and does the recursion
@MainActor
public final class Layout {
    @MainActor
    public struct BaseInfo {
        let minSize: Size
        let stretch: Stretch2D
    }

    @MainActor
    class Junction {
        let logic: any LayoutLogic
        var children: [Junction] = []
        var stretch: Stretch2D? = nil
        var minSize: Size? = nil
        var rect: Rect? = nil

        init(logic: LayoutLogic) {
            self.logic = logic
        }

        func getStretch() -> Stretch2D {
            if let stretch { return stretch }
            let sub = children.map { $0.getStretch() }
            let combo = logic.stretch(children: sub)
            stretch = combo
            return combo
        }

        func getMinSize() -> Size {
            if let minSize { return minSize }
            let sub = children.map { $0.getMinSize() }
            let size = logic.minSize(children: sub)
            minSize = size
            return size
        }

        var info: BaseInfo {
            .init(minSize: getMinSize(), stretch: getStretch())
        }

        func assignRects() {
            guard let rect else { fatalError() }
            let subInfo = children.map(\.info)
            let subRects = logic.children(fitting: rect, this: info, children: subInfo)
            for (sub, region) in zip(children, subRects) {
                sub.rect = region
                sub.assignRects()
            }
        }

        func generateLayers(context: AppContext) -> any Layer? {
            guard let rect else { fatalError() }
            let subSizes = children.map { $0.rect!.size }
            let root = logic.layer(context: context, fitting: rect, children: subSizes)
            let subs = children.compactMap { $0.generateLayers(context: context) }
            if !subs.isEmpty {
                if root == nil && subs.count == 1 {
                    return subs.first
                }
                return GroupLayer(context: context, root: root ?? EmptyLayer(), sublayers: subs)
            }
            return root
        }
    }

    var root: Junction?

    func computeLayout(for rect: Rect) {
        guard let root else { return }
        let overallMin = root.getMinSize()
        let flex = rect.size - overallMin
        if flex.width < 0 || flex.height < 0 {
            print("space too compact")
        }
        root.rect = rect
        root.assignRects()
    }

    func build(_ oobs: Oobleck) {
        root = oobs.generate()
    }

    // example of builder
    static func buildTest() {
        let l = Layout()
        l.build(
            .unit(RoundedRectVStack()).subs([
                .vStack().subs([
                    .vStack(),
                    .vStack()
                ]),
            .unit(RoundedRectVStack())
        ]))
    }
}

// Using a single type as the builder takes best advantage of code completetion.
// At the site which takes one of these you can type "." and get the list of suggestions.
// Modifiers also apply to the type and get suggested. Means that the modifiers have
// to all apply to any such object 
@MainActor
final class Oobleck {
    var data = 1

    func generate() -> Layout.Junction? {
        nil
    }

    static func unit(_ logic: any LayoutLogic) -> Oobleck {
        .init()
    }

    func subs(_ array: [Oobleck]) -> Oobleck {
        .init()
    }
}

// ----------------- example instances

@MainActor
struct RoundedRectVStack: LayoutLogic {
    var margin = EdgeInsets()
    var gap = 2.0

    // stacking logic -- probably should be centrallized
    func stretch(children: [Stretch2D]) -> Stretch2D {
        guard let combo = children.map(\.y).unified, combo.count > 0 else { return .fixed }
        return .init(x: .fixed, y: .init(rank: combo.rank, count: 1))
    }

    func minSize(children: [Size]) -> Size {
        let x = children.map(\.width).max() ?? 0
        let y = children.map(\.height).reduce(0, +)
        let gaps = gap * Double(max(0, children.count - 1))
        return .init(width: x + margin.horizontal, height: y + gaps + margin.vertical)
    }

    func children(fitting rect: Jynx2D.Rect, this: Layout.BaseInfo, children: [Layout.BaseInfo]) -> [Jynx2D.Rect] {
        var inside = rect.inset(by: margin)
        let vert = children.map(\.stretch.y).distribute(slack: rect.height - this.minSize.height)
        return (0 ..< children.count).map { i in
            let sub = children[i]
            let width = sub.stretch.x.isFixed ? sub.minSize.width : inside.width
            let height = sub.minSize.height + vert[i]
            let y = inside.y
            inside.y += height
            return .init(x: inside.x, y: y, width: width, height: height)
        }
    }

    func layer(context: AppContext, fitting rect: Rect, children: [Size]) -> any Layer? {
        RoundedRectLayer(
            context: context,
            rect: rect,
            radius: 6,
            color: Color(hex: 0x3478F6)
        )
    }
}

// custom extensions of the builder unit type allow for first-class integration of
// the custom layout feature
extension Oobleck {
    static func vStack() -> Oobleck {
        .unit(RoundedRectVStack())
    }
}

final class RoundedRectLayer: Layer {
    let canvas: Canvas
    let rect: Rect
    let radius: Double
    let color: Color

    init(context: AppContext, rect: Rect, radius: Double, color: Color) {
        self.canvas = .init(gpu: context.gpu)
        self.rect = rect
        self.radius = radius
        self.color = color
    }

    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {
        canvas.fillRoundedRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height, radius: radius, color: color)
        frame.renderPass { pass in
            canvas.render(in: pass)
        }
    }
}