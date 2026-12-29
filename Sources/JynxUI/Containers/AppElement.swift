import Jynx

/// An `AppView` where a layout puts it.
@MainActor
final class AppPlaceLayer: PlaceableLayer {
    var placement: any LayerPlacement = FillPlacement()
    private let view: AppView

    init(_ view: AppView) { self.view = view }

    var acceptsFocus: Bool { true }
    var takesKeyboardWhenClicked: Bool { true }
    var usesDrags: Bool { true }  // what they are for is up to the app
    func handle(_ event: InputEvent, in geometry: LayerGeometry) -> Bool { view.handle(event, in: geometry) }
    func textInputArea(in geometry: LayerGeometry) -> Rect? { view.textInputArea(in: geometry) }
    func endTextInput() { view.endTextInput() }
    func textFields(in geometry: LayerGeometry) -> [RealTextField] { view.textFields(in: geometry) }
    func update(_ time: FrameTime) { view.update(time) }

    var drawing: DrawStrategy {
        .pass { [view] target in
            view.displayScale = 1 / target.geometry.scale
            view.draw(target)
        }
    }
}

extension UIElement {
    /// Another app, in all the space there is:
    ///
    ///     let map = AppView(MapApp.self, in: context)
    ///     ... .hStack([sidebar, .app(map)])
    ///
    /// It is the same app wherever this is used, so it goes on running when the UI changes from one
    /// arrangement to another (with `firstFitting`, say). Only one of them can show it at a time.
    /// A click gives it the keyboard, and Tab goes to it, through its controls, and on.
    public static func app(_ view: AppView) -> UIElement {
        let stretch = Stretch()
        return UIElement(Box(width: Extent(min: 40, preferred: 240, stretch: stretch), height: Extent(min: 40, preferred: 160, stretch: stretch))) { _ in
            AppPlaceLayer(view)
        }
    }
}

extension AppPlaceLayer: FileDropRelay {
    func fileDropSite(for drag: FileDrag, in geometry: LayerGeometry) -> FileDropSite? {
        view.fileDropSite(for: drag, in: geometry)
    }
}
