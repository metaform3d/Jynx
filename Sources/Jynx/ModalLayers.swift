import Jynx2D
import JynxCore
import JynxGPU

/// How a modal layer is shown (`AppContext.showModalLayer`).
public struct ModalOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Pause the app while it's shown: the app's `update` and its other layers' updates stop,
    /// and frames are drawn on demand. Paused time is left out of the app's `FrameTime`, so a
    /// game carries on where it stopped. The modal layer itself keeps updating.
    public static let onDemand = ModalOptions(rawValue: 1 << 0)
    /// Dim what's behind with `AppContext.modalDimColor`.
    public static let fade = ModalOptions(rawValue: 1 << 1)
    /// Blur what's behind (it's drawn offscreen and given a Gaussian blur each frame).
    public static let blur = ModalOptions(rawValue: 1 << 2)
}

/// The app's modal layers: those registered, and the stack being shown.
@MainActor
final class ModalStack {
    struct Entry {
        let name: String
        let layer: any Layer
        let options: ModalOptions
        let completion: @MainActor (ModalResult) -> Void
        /// `FrameTime.elapsed` of its first frame, for the fade in.
        var start: Double?
        var appearance = 0.0
        var animation: AnimationToken?
    }

    /// What `addModalLayer` registered under a name: a layer made once, or a function that
    /// makes a fresh one each time it's shown.
    enum Source {
        case layer(any Layer)
        case factory(@MainActor () -> any Layer)
    }

    var registered: [String: Source] = [:]
    var shown: [Entry] = []
    /// The frame policy to restore once no modal pauses the app.
    var savedPolicy: FramePolicy?
    var dimColor = Color(r: 0, g: 0, b: 0, a: 0.45)
    /// Seconds to fade in.
    var fadeDuration = 0.15

    var pausesApp: Bool { shown.contains { $0.options.contains(.onDemand) } }

    func entry(for layer: any Layer) -> Entry? { shown.first { $0.layer === layer } }

    /// The layer to show for `name`: the registered one, or a new one from its factory.
    func makeLayer(named name: String) -> (any Layer)? {
        switch registered[name] {
        case .layer(let layer): layer
        case .factory(let make): make()
        case nil: nil
        }
    }

    /// The name `layer` is registered under, or is shown under if a factory made it.
    func name(of layer: any Layer) -> String? {
        if let entry = entry(for: layer) { return entry.name }
        return registered.first {
            if case .layer(let registered) = $0.value { registered === layer } else { false }
        }?.key
    }

    /// Advances the fades in.
    func update(_ time: FrameTime) {
        for i in shown.indices {
            let start = shown[i].start ?? time.elapsed
            shown[i].start = start
            shown[i].appearance = fadeDuration > 0 ? min(1, (time.elapsed - start) / fadeDuration) : 1
            if shown[i].appearance >= 1 { shown[i].animation?.end(); shown[i].animation = nil }
        }
    }
}

extension AppContext {
    /// Registers `layer` as a modal layer called `name`, without showing it: it doesn't draw
    /// or get input until `showModalLayer(name)`. Registering another layer under the same name
    /// replaces it.
    ///
    /// The layer is made once and kept. For a modal that depends on state at the moment it's
    /// shown, register a factory with `addModalLayer(_:make:)` instead.
    ///
    /// A modal layer, while shown, is above every other layer (whatever their `zIndex`) and
    /// gets all the input: nothing below it can be clicked or typed into until it's dismissed.
    /// Modals shown while another is up stack on top of it; only the top one gets input, and
    /// they're dismissed last-shown first.
    public func addModalLayer(_ name: String, _ layer: any Layer) {
        if router.contains(layer) {
            clientAPIUsageError("addModalLayer(\"\(name)\"): the layer was already added with addLayer, so it's "
                                + "always shown; a modal layer is added only with addModalLayer")
        }
        modals.registered[name] = .layer(layer)
    }

    /// Registers a modal layer called `name` that's made afresh by `make` each time
    /// `showModalLayer(name)` shows it, and let go when it's dismissed. Use it for a modal
    /// built from state: set the state, then show the modal, and the new layer is built from it.
    ///
    ///     context.addModalLayer("month") {
    ///         MonthLayer(context, model.selectedMonth)
    ///     }
    ///     ...
    ///     model.selectedMonth = 3
    ///     context.showModalLayer("month")
    ///
    /// Registering another layer or factory under the same name replaces it; one that's shown
    /// stays up until it's dismissed.
    public func addModalLayer(_ name: String, make: @escaping @MainActor () -> any Layer) {
        modals.registered[name] = .factory(make)
    }

    /// Unregisters a modal layer, dismissing it (as `.cancel`) first if it's shown.
    public func removeModalLayer(_ name: String) {
        while modals.shown.contains(where: { $0.name == name }) {
            dismissModalLayer(.cancel)
        }
        modals.registered[name] = nil
    }

    /// Shows the modal layer registered as `name` on top of everything, until it's dismissed
    /// with `dismissModalLayer`. Then
    /// `completion` gets the result. Showing a modal that's already shown does nothing. A modal
    /// registered with a factory gets a new layer from it now.
    ///
    ///     context.showModalLayer("settings", [.onDemand, .fade]) { result in
    ///         if result == .ok { model.apply() }
    ///     }
    public func showModalLayer(_ name: String, _ options: ModalOptions = [.fade],
                               completion: @escaping @MainActor (ModalResult) -> Void = { _ in }) {
        guard modals.registered[name] != nil else {
            let known = modals.registered.keys.sorted().map { "\"\($0)\"" }.joined(separator: ", ")
            clientAPIUsageError("showModalLayer: no modal layer called \"\(name)\" "
                                + (known.isEmpty ? "(none have been added with addModalLayer)" : "(there are: \(known))"))
            return
        }
        // Checked before making the layer, so a factory isn't called for a modal that's up.
        guard !modals.shown.contains(where: { $0.name == name }) else { return }
        guard let layer = modals.makeLayer(named: name), modals.entry(for: layer) == nil else { return }
        if router.contains(layer) {
            clientAPIUsageError("showModalLayer(\"\(name)\"): the layer was added with addLayer, so it's always "
                                + "shown; a modal layer's factory must make a layer that isn't added")
            return
        }
        if options.contains(.onDemand), !modals.pausesApp {
            modals.savedPolicy = frames.policy
            frames.policy = .onDemand
        }
        modals.shown.append(ModalStack.Entry(name: name, layer: layer, options: options, completion: completion,
                                             animation: options.isDisjoint(with: [.fade, .blur]) ? nil : frames.beginAnimation()))
        router.pushModal(layer)
        frames.requestFrame()
    }

    /// Closes the top modal layer and calls its completion with `result`. Nothing happens if
    /// no modal is shown.
    public func dismissModalLayer(_ result: ModalResult = .cancel) {
        guard var entry = modals.shown.popLast() else { return }
        entry.animation?.end()
        entry.animation = nil
        router.popModal(entry.layer)
        if !modals.pausesApp, let policy = modals.savedPolicy {
            modals.savedPolicy = nil
            frames.policy = policy
        }
        frames.requestFrame()
        entry.completion(result)  // last: it may show another modal
    }

    /// The names of the modal layers being shown, bottom to top.
    public var shownModalLayers: [String] { modals.shown.map(\.name) }

    /// Whether `layer` is being shown as a modal.
    public func isShownAsModal(_ layer: any Layer) -> Bool { modals.entry(for: layer) != nil }

    /// Whether a modal shown with `.onDemand` has paused the app.
    public var isPausedByModal: Bool { modals.pausesApp }

    /// The colour `.fade` puts over what's behind a modal (black at 45% by default).
    public var modalDimColor: Color {
        get { modals.dimColor }
        set { modals.dimColor = newValue; frames.requestFrame() }
    }
}

/// Draws the dimming and blurring behind modal layers. Each pass into a target of a new size
/// gets its own canvas: a canvas's pass-size uniform is shared by everything it draws in a frame.
@MainActor
final class ModalBackdrop {
    private let gpu: GPUContext
    /// For passes the size of the app's frame: dims and the blurred composite.
    private lazy var frameCanvas = Canvas(gpu: gpu)
    /// For scaling the source down to half size.
    private lazy var halfCanvas = Canvas(gpu: gpu)
    private var source: RenderTarget?
    /// Half the size of `source`, rounded up.
    private var halves: (blurred: RenderTarget, scratch: RenderTarget)?
    private lazy var gaussian = GaussianBlur(gpu: gpu)

    init(gpu: GPUContext) { self.gpu = gpu }

    func dim(_ frame: GPUFrame, color: Color, amount: Double) {
        guard amount > 0, color.a > 0 else { return }
        frame.renderPass(clear: nil) { pass in
            frameCanvas.fillRect(x: 0, y: 0, width: Double(frame.width), height: Double(frame.height),
                                 color: color.opacity(color.a * amount))
            frameCanvas.render(in: pass)
        }
    }

    /// A full-size offscreen target to draw what's behind the modal into.
    func sourceTarget(width: Int, height: Int) -> RenderTarget {
        if let source, source.width == width, source.height == height { return source }
        let made = gpu.makeRenderTarget(width: width, height: height, label: "modal backdrop")
        source = made
        halves = nil
        return made
    }

    /// Draws `source` into `frame` sharp, then blurred over it at `amount` (0...1). The blur is
    /// a Gaussian with a sigma of about 4 pixels. It's done at half size, which looks the same
    /// (the blur leaves no finer detail) for a quarter of the pixels.
    func drawBlurred(_ source: RenderTarget, into frame: GPUFrame, amount: Double) {
        let (half, scratch) = halfTargets(for: source)
        // Twice the half size: a pixel more than the source where that is odd. Scaling by exactly 2
        // gives every pixel the same weight; the extra row or column repeats the source's edge.
        let doubled = PixelRect(x: 0, y: 0, width: half.width * 2, height: half.height * 2)
        frame.offscreen(half).renderPass(clear: Color(r: 0, g: 0, b: 0, a: 0)) { pass in
            halfCanvas.drawImage(source.color, x: 0, y: 0, width: Double(half.width), height: Double(half.height), source: doubled)
            halfCanvas.render(in: pass)
        }
        gaussian.blur(half, using: scratch, in: frame)
        frame.renderPass(clear: nil) { pass in
            if amount < 1 {
                frameCanvas.drawImage(source.color, x: 0, y: 0, width: Double(frame.width), height: Double(frame.height))
            }
            frameCanvas.drawImage(half.color, x: 0, y: 0, width: Double(doubled.width), height: Double(doubled.height),
                                  tint: .white.opacity(amount))
            frameCanvas.render(in: pass)
        }
    }

    private func halfTargets(for source: RenderTarget) -> (blurred: RenderTarget, scratch: RenderTarget) {
        if let halves { return halves }
        func make(_ label: String) -> RenderTarget {
            gpu.makeRenderTarget(width: (source.width + 1) / 2, height: (source.height + 1) / 2, label: label)
        }
        let made = (blurred: make("modal blur"), scratch: make("modal blur scratch"))
        halves = made
        return made
    }
}

/// Blurs a render target in place: see blur.wgsl.
@MainActor
final class GaussianBlur {
    private let gpu: GPUContext
    private let sampler: Sampler
    private let horizontal: RenderPipeline
    private let vertical: RenderPipeline
    /// What the bind groups were made for.
    private var targets: (image: RenderTarget, scratch: RenderTarget)?
    private var groups: (image: BindGroup, scratch: BindGroup)?

    init(gpu: GPUContext) {
        self.gpu = gpu
        sampler = gpu.makeSampler()
        let module = gpu.makeShaderModule(.blur, label: "blur")
        func pipeline(_ entry: String) -> RenderPipeline {
            gpu.makeRenderPipeline(RenderPipelineDescriptor(
                label: "blur", module: module, fragmentEntry: entry, colorFormat: gpu.surfaceFormat))
        }
        horizontal = pipeline("fs_horizontal")
        vertical = pipeline("fs_vertical")
    }

    /// `scratch` must be the same size as `image`. Its contents are lost.
    func blur(_ image: RenderTarget, using scratch: RenderTarget, in frame: GPUFrame) {
        if targets?.image !== image || targets?.scratch !== scratch {
            func group(_ pipeline: RenderPipeline, reading target: RenderTarget) -> BindGroup {
                gpu.makeBindGroup(pipeline: pipeline, group: 0, entries: [.texture(0, target.color), .sampler(1, sampler)])
            }
            targets = (image, scratch)
            groups = (group(horizontal, reading: image), group(vertical, reading: scratch))
        }
        guard let groups else { return }
        draw(horizontal, groups.image, into: scratch, in: frame)
        draw(vertical, groups.scratch, into: image, in: frame)
    }

    private func draw(_ pipeline: RenderPipeline, _ group: BindGroup, into target: RenderTarget, in frame: GPUFrame) {
        frame.offscreen(target).renderPass(clear: Color(r: 0, g: 0, b: 0, a: 0)) { pass in
            pass.setPipeline(pipeline)
            pass.setBindGroup(0, group)
            pass.draw(vertexCount: 3)
        }
    }
}
