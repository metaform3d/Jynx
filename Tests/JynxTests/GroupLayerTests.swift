@testable import Jynx
import Testing

@MainActor
@Suite struct GroupLayerTests {
    /// A 600 x 400 app; a group whose root is the right half, with its (0, 0) in the root's
    /// middle; a badge sublayer in the root's top-left 100 x 100; and an overlay above the group.
    func make() -> (LayerRouter, app: StubLayer, group: GroupLayer, root: StubLayer, badge: StubLayer, overlay: StubLayer) {
        var unused: [String] = []
        let router = LayerRouter()
        router.appSize = Size(width: 600, height: 400)
        let app = StubLayer("app", log: &unused)
        router.base = app
        let root = StubLayer("root", log: &unused)
        root.placement = LayerPlacement(size: .fraction(width: 0.5, height: 1), pin: .topRight, origin: .middleCenter)
        let badge = StubLayer("badge", log: &unused)
        badge.placement = LayerPlacement(size: .fixed(width: 100, height: 100), pin: .topLeft)
        badge.zIndex = 100  // above the root, but only within the group
        let group = GroupLayer(frames: FrameScheduler(policy: .onDemand), context: nil, root: root, zIndex: 1, sublayers: [badge])
        router.add(group)
        let overlay = StubLayer("overlay", log: &unused, region: (0, 350))  // over the left of the badge
        overlay.zIndex = 5
        router.add(overlay)
        return (router, app, group, root, badge, overlay)
    }

    func down(_ router: LayerRouter, _ x: Double, _ y: Double) {
        _ = router.handle(.pointerDown(PointerEvent(x: x, y: y, button: .primary)))
        _ = router.handle(.pointerUp(PointerEvent(x: x, y: y, button: .primary)))
    }

    @Test func theGroupTakesOnePlaceInTheStack() {
        let (router, _, group, _, badge, overlay) = make()
        #expect(router.layers.count == 2)
        #expect(router.layers[0] === group && router.layers[1] === overlay)
        #expect(group.sublayers.count == 1 && group.sublayers[0] === badge)
        // The badge's zIndex is 100, but the overlay (5) is above the whole group.
        down(router, 320, 50)
        #expect(overlay.log.contains("down 320,50"))
        #expect(!badge.log.contains { $0.hasPrefix("down") })
    }

    @Test func membersGetEventsInTheirOwnCoordinates() {
        let (router, _, _, root, badge, _) = make()
        down(router, 360, 50)  // on the badge, right of the overlay
        #expect(badge.log.contains("down 60,50"))  // from the badge's corner at (300, 0)
        down(router, 450, 300)  // on the root only
        #expect(root.log.contains("down 0,100"))  // the root's (0, 0) is its middle, (450, 200)
        #expect(!badge.log.contains("down 150,300"))
    }

    @Test func outsideTheRootGoesBelowTheGroup() {
        let (router, app, _, root, badge, overlay) = make()
        router.remove(overlay)
        down(router, 100, 50)  // the left half: not the group's
        #expect(app.log.contains("down 100,50"))
        // Where the root doesn't take the pointer, it goes through the group too.
        root.region = (1000, 2000)
        down(router, 500, 300)
        #expect(app.log.contains("down 500,300"))
        #expect(!badge.log.contains { $0.hasPrefix("down") })
    }

    @Test func hoverMovesBetweenMembers() {
        let (router, _, _, root, badge, _) = make()
        _ = router.handle(.pointerMove(PointerEvent(x: 360, y: 50, button: .none)))
        _ = router.handle(.pointerMove(PointerEvent(x: 500, y: 300, button: .none)))
        #expect(badge.log.contains("enter") && badge.log.contains("exit"))
        #expect(root.log.contains("enter"))
    }

    @Test func keysGoToTheFocusedMemberThenDown() {
        let (router, _, group, root, badge, _) = make()
        down(router, 360, 50)  // focuses the group in the app, and the badge in the group
        #expect(router.focused === group)
        badge.takesKeys = false
        root.log = []; badge.log = []
        _ = router.handle(.keyDown(.enter))
        #expect(badge.log.contains { $0.hasPrefix("keyDown") })
        #expect(root.log.contains { $0.hasPrefix("keyDown") })  // the badge didn't use it
    }

    @Test func groupFocusComesAndGoes() {
        let (router, _, _, _, badge, overlay) = make()
        down(router, 360, 50)
        #expect(badge.log.contains("focus"))
        down(router, 100, 50)  // the overlay
        #expect(router.focused === overlay)
        #expect(badge.log.last == "blur")
    }

    @Test func negativeSublayersGoUnderTheRoot() {
        let (router, _, group, root, _, _) = make()
        var unused: [String] = []
        let under = StubLayer("under", log: &unused)
        under.zIndex = -1
        group.add(under)
        #expect(group.sublayers.first === under)
        down(router, 500, 300)
        #expect(root.log.contains { $0.hasPrefix("down") })
        #expect(!under.log.contains { $0.hasPrefix("down") })
    }

    @Test func theAppFindsLayersInsideGroups() {
        let (router, _, group, _, badge, _) = make()
        #expect(router.geometry(of: group)?.rect == Rect(x: 300, y: 0, width: 300, height: 400))
        #expect(router.geometry(of: badge)?.rect == Rect(x: 300, y: 0, width: 100, height: 100))
        // A group inside the group: found too, and placed in the inner group's root.
        var unused: [String] = []
        let innerRoot = StubLayer("inner", log: &unused)
        innerRoot.placement = LayerPlacement(size: .fixed(width: 50, height: 50), pin: .bottomRight)
        let dot = StubLayer("dot", log: &unused)
        dot.placement = LayerPlacement(size: .fixed(width: 10, height: 10), pin: .middleCenter)
        let inner = GroupLayer(frames: FrameScheduler(policy: .onDemand), context: nil, root: innerRoot, sublayers: [dot])
        group.add(inner)
        #expect(router.geometry(of: dot)?.rect == Rect(x: 570, y: 370, width: 10, height: 10))
        #expect(group.holds(dot) && !group.holds(router.base!))
    }

    @Test func sublayersCanBePlacedOnSiblingsAndTheRoot() {
        let (router, _, group, root, badge, _) = make()
        var unused: [String] = []
        let tag = StubLayer("tag", log: &unused)
        tag.placement = LayerPlacement(parent: badge, size: .fixed(width: 20, height: 20), pin: .bottomRight)
        let corner = StubLayer("corner", log: &unused)
        corner.placement = LayerPlacement(parent: root, size: .fixed(width: 30, height: 30), pin: .bottomLeft)
        let errors = usageErrors {
            group.add(tag)
            group.add(corner)
            _ = router.geometries()
        }
        #expect(errors.isEmpty)
        #expect(router.geometry(of: tag)?.rect == Rect(x: 380, y: 80, width: 20, height: 20))
        #expect(router.geometry(of: corner)?.rect == Rect(x: 300, y: 370, width: 30, height: 30))
    }

    @Test func addingTheRootOrItselfIsAMistake() {
        let (_, _, group, root, _, _) = make()
        let errors = usageErrors {
            group.add(root)
            group.add(group)
        }
        #expect(errors.count == 2)
        #expect(group.sublayers.count == 1)
    }
}
