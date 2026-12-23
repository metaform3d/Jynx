import Jynx
import JynxUI2
import Testing

// Trial layouts, to see whether the `Layout` protocol is enough. Not part of the library.

final class StubLayer: Layer {
    func draw(_ frame: GPUFrame, in geometry: LayerGeometry) {}
}

/// A layer at a fixed size.
struct Fixed: Layout {
    let layer: any Layer
    let width, height: Double
    func arrange(in space: Size) -> Arrangement {
        let size = Size(width: width, height: height)
        return Arrangement(size: size, items: [.init(layer: layer, rect: Rect(x: 0, y: 0, width: width, height: height))])
    }
}

/// Children one below the other.
struct Column: Layout {
    let spacing: Double
    let children: [any Layout]
    func arrange(in space: Size) -> Arrangement {
        var result = Arrangement(size: .zero)
        var y = 0.0
        for child in children {
            let part = child.arrange(in: Size(width: space.width, height: max(0, space.height - y)))
            result.add(part, x: 0, y: y)
            result.size = Size(width: max(result.size.width, part.size.width), height: y + part.size.height)
            y = result.size.height + spacing
        }
        return result
    }
}

/// The first option that fits, or the last.
struct FirstFitting: Layout {
    let options: [any Layout]
    func arrange(in space: Size) -> Arrangement {
        var result = Arrangement(size: .zero)
        for option in options {
            result = option.arrange(in: space)
            if result.size.width <= space.width && result.size.height <= space.height { break }
        }
        return result
    }
}

@MainActor
@Suite struct LayoutTests {
    @Test func nestedColumnsOffsetTheirItems() {
        let a = StubLayer(), b = StubLayer(), c = StubLayer()
        let layout = Column(spacing: 10, children: [
            Fixed(layer: a, width: 50, height: 20),
            Column(spacing: 5, children: [Fixed(layer: b, width: 80, height: 20), Fixed(layer: c, width: 30, height: 20)]),
        ])
        let result = layout.arrange(in: Size(width: 200, height: 200))
        #expect(result.size == Size(width: 80, height: 75))
        #expect(result.items.map(\.rect.y) == [0, 30, 55])
        #expect(result.items.map { ObjectIdentifier($0.layer) } == [a, b, c].map(ObjectIdentifier.init))
    }

    @Test func choosingAnOptionNeedsNothingExtra() {
        let wide = StubLayer(), narrow = StubLayer()
        let layout = FirstFitting(options: [Fixed(layer: wide, width: 300, height: 20), Fixed(layer: narrow, width: 100, height: 40)])
        #expect(layout.arrange(in: Size(width: 400, height: 100)).items.first?.layer === wide)
        #expect(layout.arrange(in: Size(width: 200, height: 100)).items.first?.layer === narrow)
    }
}
