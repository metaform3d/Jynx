import Jynx2D
import JynxCore
import JynxGPU
@testable import JynxUI
import Testing

@MainActor
@Suite struct ShapeTests {
    @Test func shapesFillTheirFrame() {
        let rect = Rectangle().frame(width: 40, height: 20)
        let pill = Capsule().flex()
        let root = UIRoot(content: HStack(spacing: 0, alignment: .stretch) { rect; pill })
        root.layout(width: 100, height: 20)
        #expect(rect.frame == Rect(x: 0, y: 0, width: 40, height: 20))
        #expect(pill.frame == Rect(x: 40, y: 0, width: 60, height: 20))
    }

    @Test func circleIsSizedAroundItsChildrenAndStaysRound() {
        let label = Node().frame(width: 30, height: 10)
        let badge = Circle { label }.padding(2)
        #expect(badge.measure(Size(width: .infinity, height: .infinity)) == Size(width: 34, height: 34))
    }

    @Test func colours() {
        let plain = Rectangle(), stroked = Circle().stroke(Color(hex: 0xFF0000), width: 2), themed = Ellipse().fill(\.accent)
        let root = UIRoot(content: VStack { plain; stroked; themed })
        root.layout(width: 100, height: 100)
        #expect(plain.fillColor == Theme.light.text)  // nothing set: the text colour
        #expect(stroked.fillColor == nil && stroked.strokeColor == Color(hex: 0xFF0000) && stroked.lineWidth == 2)
        #expect(themed.fillColor == Theme.light.accent)
        root.theme = .dark
        root.layout(width: 100, height: 100)
        #expect(themed.fillColor == Theme.dark.accent)
    }

    @Test func shapesStopThePointer() {
        let shape = RoundedRectangle(cornerRadius: 4).frame(width: 50, height: 50)
        let empty = Node().frame(width: 50, height: 50)
        let root = UIRoot(content: HStack(spacing: 0) { shape; empty })
        root.layout(width: 100, height: 50)
        #expect(shape.blocksPointer(x: 25, y: 25))
        #expect(!empty.blocksPointer(x: 75, y: 25))
    }

    @Test func imageWithoutTextureTakesNoSpace() {
        let image = ImageView(nil)
        let root = UIRoot(content: VStack { image })
        root.layout(width: 100, height: 100)
        #expect(image.measure(Size(width: 100, height: 100)) == .zero)
        #expect(!image.blocksPointer(x: 0, y: 0))
    }

    @Test func imageNaturalSizeShrinksToFit() {
        #expect(ImageView.naturalSize(Size(width: 200, height: 100), fitting: Size(width: .infinity, height: .infinity))
            == Size(width: 200, height: 100))
        #expect(ImageView.naturalSize(Size(width: 200, height: 100), fitting: Size(width: 100, height: .infinity))
            == Size(width: 100, height: 50))
        #expect(ImageView.naturalSize(Size(width: 200, height: 100), fitting: Size(width: 300, height: 25))
            == Size(width: 50, height: 25))
    }

    @Test func imagePlacement() {
        let src = PixelRect(x: 0, y: 0, width: 200, height: 100)
        let bounds = Rect(x: 10, y: 10, width: 100, height: 100)

        let fit = ImageView.placement(of: src, in: bounds, mode: .fit)
        #expect(fit.dest == Rect(x: 10, y: 35, width: 100, height: 50))
        #expect(fit.source == src)

        let fill = ImageView.placement(of: src, in: bounds, mode: .fill)
        #expect(fill.dest == bounds)
        #expect(fill.source == PixelRect(x: 50, y: 0, width: 100, height: 100))  // the middle square

        let stretch = ImageView.placement(of: src, in: bounds, mode: .stretch)
        #expect(stretch.dest == bounds && stretch.source == src)

        // A sub-rectangle of a sheet stays within it.
        let cell = PixelRect(x: 64, y: 32, width: 32, height: 16)
        let cropped = ImageView.placement(of: cell, in: Rect(x: 0, y: 0, width: 16, height: 16), mode: .fill)
        #expect(cropped.source == PixelRect(x: 72, y: 32, width: 16, height: 16))
    }
}
