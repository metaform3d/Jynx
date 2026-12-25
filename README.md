# Jynx

Swift apps and games that run natively on Linux (SDL3 + wgpu-native/Vulkan) and in the
browser (WebAssembly; WebGPU when available, otherwise WebGL2) from the same source.

## Layout

| Path | What |
|---|---|
| `Sources/JynxCore` | Platform-free basics: `FrameScheduler`, input events, `AppConfig`, number formatting (`formatted(decimals:)`, `percent()`, `counted(_:)`). No Foundation. Re-exports the C library for `sin`, `cos`..., and CommonCore: vectors (`Vec2`/`Vec3`/`Vec4`), `Mat3`/`Mat4`/`Quat`, `Color`/`ColorF`, `JSON` (Codable), `Random`, `AnimationCurve` easing. |
| `Sources/JynxGPU` | WebGPU-shaped GPU API, held to what WebGL2 can do. `Native/` = wgpu-native; `Web/` = WebGPU or WebGL2, picked at startup. |
| `Sources/JynxUI` | Retained UI: `Node` tree, stacks, `Grid`, controls, `ForEach`, `ScrollView`, focus, `UIRoot`. Driven by `@Observable` models. |
| `Sources/Jynx2D` | Immediate-mode 2D: `Canvas` (shapes, paths, images, sprites, text), `Sprite`, `Image` (PNG/JPEG decoding), `Font`, `Path`, `Transform2D`. |
| `Sources/JynxAudio` | Sound: `Audio` (output), `Sound` (decoded files, samples), `Tone`, `SoundPlayer`, `AudioGroup`, `Envelope` (ADSR). Natively SDL3 audio with a Swift `Mixer`; in the browser, Web Audio nodes. |
| `Sources/CJynxAudio` | stb_vorbis v1.25 (public domain / MIT): Ogg Vorbis decoding, native builds only. |
| `Sources/CJynxText` | stb_truetype (public domain) and the built-in font: Noto Sans, subset, SIL OFL 1.1 (`OFL.txt`). |
| `Sources/CJynxImage` | stb_image v2.34 (public domain / MIT), PNG and JPEG only. |
| `Plugins/JynxShaders`, `Sources/JynxShaderTool` | Build plugin: each `.wgsl` file becomes `ShaderSource.<name>`, with GLSL for WebGL2 made by naga. |
| `Sources/Jynx` | `App` protocol, layers and input routing (`Layer`, `UILayer`, `AppView`), and the run loops: `Platform/SDLRunner.swift` (native), `Platform/WebRunner.swift` (browser), `Platform/SDLMainExecutor.swift` (main-actor tasks natively). |
| `Sources/CWGPU`, `Sources/CSDL3` | C module maps for wgpu-native and SDL3. |
| `Examples/` | `HelloTriangle`, `SpinningCube` (continuous, 3D, depth, text overlay), `ClickCounter` (on demand, input, animation, async), `CanvasDemo` (2D drawing and text), `UIDemo` (JynxUI2: a to-do list), `AppViewDemo` (apps embedded in an adaptive UI), `SpriteDemo` (a sprite sheet loaded from `Assets/`, and a `SpriteLayer`), `AudioDemo` (music and effects from `Assets/`, groups, a keyboard synth with an ADSR envelope). |
| `Tests/` | Unit tests (`swift test`). |
| `Web/index.html` | Page template for browser builds. |
| `Scripts/` | Build, run and serve scripts. |

## One-time setup

Jynx depends on [CommonCore](../CommonCore), a sister package shared with LCommon, by path:
check it out next to Jynx (`../CommonCore`).

```bash
sudo apt install libsdl3-dev binaryen brotli
Scripts/fetch-wgpu.sh          # pinned wgpu-native into Vendor/ (checksum-verified)
# naga (WGSL -> GLSL for WebGL2), version matched to wgpu-native 29; needs Rust (rustup.rs):
cargo install naga-cli --version 29.0.4 --locked
```

naga is found on PATH, in `~/.cargo/bin`, or at `$JYNX_NAGA`. Native builds work without it
(with a warning); `Scripts/build-web.sh` requires it.

The WebAssembly Swift SDK must match the toolchain version exactly (`swift --version`, `swift sdk list`).

## Shaders

Write shaders in WGSL, in `.wgsl` files inside a target that lists `plugins: ["JynxShaders"]`.
`triangle.wgsl` becomes `ShaderSource.triangle`:

```swift
let shader = gpu.makeShaderModule(.triangle, label: "triangle")
```

Limits, enforced on every backend so nothing works only natively: bind groups 0–2,
bindings 0–7 per group, uniform buffers only (no storage buffers or compute), no
non-zero `firstInstance`. Textures are RGBA8 without mipmaps. WebGL2 has no separate
samplers, so each texture is sampled with the first sampler in its bind group: keep a texture
and its sampler in the same group.

Render passes: `frame.renderPass(clear: color)` starts by filling the target; `clear: nil`
keeps what earlier passes drew this frame, which is how layers draw over each other. To draw
offscreen, make a `RenderTarget` (`gpu.makeRenderTarget(width:height:)`, in the window's
format, with its own depth buffer) and draw into `frame.offscreen(target)`; sample
`target.color` afterwards. On WebGL2 its rows are stored bottom-up (`color.isFlipped`):
`Canvas.drawImage` allows for that, but your own shaders must flip v themselves.

## 2D drawing

`Canvas` (module `Jynx2D`, re-exported by `Jynx`) records shapes and text each frame and
draws them in a few batched draw calls:

```swift
let canvas = Canvas(gpu: context.gpu)          // once, in init(context:)

func draw(_ frame: GPUFrame) {
    canvas.fillRoundedRect(x: 20, y: 20, width: 200, height: 80, radius: 12, color: Color(hex: 0x3478F6))
    canvas.fillText("Hello", x: 40, y: 70, size: 24, color: .white)
    frame.renderPass(clear: .black) { pass in canvas.render(in: pass) }
}
```

- Coordinates are drawable pixels (same as pointer events), origin top-left; `translate`,
  `scale`, `rotate`, `save`/`restore`/`withState`, and `clip` (a rectangle) change them.
- Shapes: rects, rounded rects, circles, ellipses, lines, and `Path` (lines, quadratic and
  cubic curves, arcs) to fill or stroke. Edges are anti-aliased. Fills handle convex and
  concave outlines, but not self-intersecting ones or holes. Strokes use miter joins, with
  butt or square caps.
- Images: `canvas.makeImage(width:height:rgba:)`, or a file loaded with `Assets` (below), then
  `drawImage`.
- Sprites: see below.
- Text: `fillText` (alignment, baseline, multiple lines) and `measureText`. Fonts come from
  `.ttf`/`.otf` bytes (`Font(data:)`) or `Font.default`. Layout is left to right with kerning,
  one glyph per Unicode scalar: fine for Latin, Greek and Cyrillic, but no complex shaping.
  `Font.default` covers Latin, Latin-1 and Latin Extended-A; `Scripts/make-default-font.py`
  regenerates it (needs `pip install fonttools`).
- It can draw in passes with or without a depth buffer, so it also works as an overlay on 3D
  (see `SpinningCube`).

### Sprites

A `Sprite` is a sprite sheet: a texture with images of equal size in a grid. `rect` is sprite 0
in the texture's pixels, `originX`/`originY` the pivot inside it, `scale` a default size,
`stepX`/`stepY` the distance from one column or row to the next (gaps allowed), and `columns`
how many sprites a row holds. Sprite `i` is at column `i % columns`, row `i / columns`. Use
`filter: .nearest` for pixel art.

```swift
let hero = Sprite(texture: sheet, rect: Rect(x: 0, y: 0, width: 32, height: 32),
                  originX: 16, originY: 30, columns: 8)
canvas.drawSprite(hero, SpriteInfo(x: 200, y: 150, angle: 0.3, scale: 2, index: frame,
                                   tint: .white, fade: hit, dissolve: 0))
```

A draw puts the pivot at (x, y), rotates around it by `angle` (radians, clockwise on screen) and
scales by `scale` on top of the sprite's own. Colours: `rgb * (1 - fade) + tint`, and alpha
`* (1 - dissolve)`. So `fade: 1, tint: .white` is a white silhouette, `tint` alone brightens,
and `dissolve` fades the sprite out. Sprites share batches with the rest of the canvas.
`sprite.bounds(info)` gives the box a draw covers. `sprite.contains(x:y:info, alphaCutoff:)` says
whether it covers a point: with a `mask` (an `AlphaMask`, the texture's alpha kept on the CPU),
pixels more transparent than the cutoff (0.5 by default) don't count; without one, the whole rect
does. `assets.maskedImage(_:)` loads a texture and its mask together.

### Sprite layers

`SpriteLayer<ID, Data>` keeps sprites instead of drawing them each frame: add them once, change
them when they change, and the layer draws them. Each `SpriteInstance` has a `sprite`, its
`info`, a `zIndex`, an `isHidden` flag and the client's `data`, and is found by its `ID`:

```swift
let field = SpriteLayer<Int, Drift>(context: context, placement: LayerPlacement(origin: .middleCenter))
context.addLayer(field)
field.add(7, sprite: ball, info: SpriteInfo(x: 0, y: 0), zIndex: 2, data: Drift(dx: 30, dy: 0))
field.update(7) { $0.info.x += $0.data.dx * dt }          // or field[7], field.updateAll, field.remove(7)
```

- Order: higher `zIndex` draws later, on top. By convention the app below is at 0, so
  positive values sit above it. Equal values draw in the order they were added.
- Hidden sprites, and those whose bounds lie wholly outside the layer's rect, aren't drawn
  (`drawnCount` says how many were). Sprite layers clip to their rect by default
  (`clipsToRect`, below).
- Positions are in the layer's coordinates, so its placement's origin and scale make it a
  scrolling world view, a mini-map or a HUD.
- Changes ask for a frame, so on-demand apps redraw by themselves.
- The pointer passes through unless `takesPointer` is set; then it is caught over visible
  sprites and goes to `onInput`. `sprite(atX:y:)` finds the front-most sprite at a point,
  skipping pixels more transparent than `alphaCutoff` in sprites with a mask.

### Assets

Files to load at runtime go in an `Assets` folder next to the app's source (exclude it from the
target: `exclude: ["Assets"]` in Package.swift). Load them by path within it:

```swift
let assets = Assets(context)                         // in init(context:)
Task { model.sheet = try await assets.image("ball-sheet.png") }  // or assets.data(_:) for bytes,
                                                                 // assets.sound(_:) for audio
```

Natively they come from `$JYNX_ASSETS`, else an `assets` folder next to the executable (copy
them there to ship), else the source's `Assets` folder (so `swift run` needs no setup). In the
browser they are fetched from `assets/`, which `Scripts/build-web.sh` fills from the product's
`Assets` folder. Loading is `async` because the browser only fetches that way; keep loaded
things in an `@Observable` model and the frame after loading draws them.

## Sound

`context.audio` (the process-wide `Audio.shared`) plays sounds and tones:

```swift
let coin = try await assets.sound("coin.wav")       // WAV or Ogg Vorbis everywhere
context.audio.play(coin, pan: -0.5, rate: 1.2)      // fire and forget, in .effects

let music = SoundPlayer(try await assets.sound("theme.ogg"), in: .music, loops: true)
music.play(); music.pause(); music.play()           // carries on where it was
music.stop(fadeOut: 2)                              // fades, then stopped; onFinish is called
music.rate = 1.1; music.seek(to: 30); music.position
```

- **Sounds** come from files (`Assets.sound`, `Sound.decode`) or from samples made in code
  (`Sound(samples:channels:sampleRate:)`, `Sound.noise()`). Natively WAV (integer or float)
  and Ogg Vorbis decode; the browser decodes whatever it supports (also MP3 and AAC). Files are
  decoded whole into memory: fine for effects and short loops, heavy for long music natively
  (see `docs/design-issues.md`).
- **Players** (`SoundPlayer`) play one source with `play` / `pause` / `stop` / `restart` /
  `seek`, and `volume`, `pan`, `rate` and `loops` that can change while playing (smoothed, so
  sliders don't click). `state` and the settings are `@Observable`. `Audio.play` makes one
  and keeps it alive until the sound ends; keep your own to control it.
- **Groups** (`AudioGroup`) set volume by kind of sound: `master`, with `music`, `effects`,
  `interface`, `speech` and `ambience` inside it, and more from `audio.makeGroup("steps", in:
  .effects)`. A sound's level is its volume times every group's around it. Each group has
  `volume`, `isMuted`, `isPaused` (holds its sounds where they are) and `stopAll()`.
- **Tones and envelopes**: `Tone(.square, note: 3)` (or `frequency:`) is a continuous sine,
  square, sawtooth or triangle wave. An `Envelope(attack:decay:sustain:release:)` shapes any
  player's loudness: `play()` starts the attack, `stop()` the release, and `play(for:)` lets go
  by itself after a time. A key-held synth note is `play()` on key down and `stop()` on key up.

Natively, output opens on the first sound (SDL3 audio, 48 kHz stereo float, mixed in Swift on
SDL's audio thread; `SDL_AUDIO_DRIVER=disk` writes it to a file instead, for tests). In the
browser, sound starts once the person first clicks, taps or presses a key, as browsers require.

## Apps and frames

An app is a type conforming to `App`, marked `@main`. It gets an `AppContext` (`gpu`,
`frames`, its size `width` x `height` in pixels, `displayScale`, its layers), receives input
in `handle(_:)` (returning true if it used the event), and draws in `update(_:)` + `draw(_:)`.
All three have defaults, so an app whose layers do everything is just an `init`. Use
`context.width` or `frame.width` for sizes, not `gpu.width`: the app may not fill the window.

`AppConfig.frames` picks the frame policy:

- `.continuous`: a frame every display refresh (games).
- `.onDemand`: a frame only when needed, otherwise no CPU or GPU use at all. Frames are
  triggered by changes to `@Observable` state that `draw` read (tracked automatically),
  `frames.requestFrame()`, resizes, and while an animation token is held:
  `let token = frames.beginAnimation()` ... `token.end()`.

`Task { @MainActor in ... }` and `Task.sleep` work on both platforms. Natively, a custom main
executor (Swift 6.4's experimental `ExecutorFactory`) runs main-actor jobs from the SDL loop.

### Mistakes in API use

Jynx is as forgiving as it can be, but some mistakes stop something expected from happening, and
they're confusing to track down from their effects:
- showing a modal layer under a name that was never added, or using one layer both ways;
- a layer whose `placement.parent` isn't one of the app's layers, or leads back to itself;
- two `Persistent` values with one key, or a value that can't be encoded;
- a `Grid` with no columns, or a `SizeSelector` with no options.

These call `clientAPIUsageError(_:)`. In debug builds it stops right there with `fatalError`, so
under a debugger the backtrace leads to the app's own call. Release builds print the message
once and carry on with a fallback (the modal isn't shown, the layer is placed in the app...).
Set `APIUsageErrors.handler` to collect the messages instead, in tests for example. Your own
code can call `clientAPIUsageError` too.

### Saved state

`Persistent` keeps a `Codable` value between runs: it loads the value when created and saves
it whenever it changes. It's `@Observable`, so UI and drawing that read it update.

```swift
struct Settings: Codable { var volume = 0.8; var darkMode = false }

let settings = Persistent("settings", default: Settings())  // keep it: it saves while it lives
settings.volume = 0.5                                        // members read and write directly
Slider(value: Binding(settings, \.volume))                   // and bind
settings.reset()                                             // back to the default
```

- Where: natively `~/.local/share/<id>/<key>.json` (`$XDG_DATA_HOME`, or `$JYNX_STATE_DIR` to
  override); in the browser, localStorage key `<id>/<key>`. `id` is `AppConfig.id`, which
  defaults to the title in lower case with dashes ("Jynx UI" -> `jynx-ui`); set it so a
  rename keeps old saves.
- When: changes made in one turn of the main actor are written together, only if the text
  differs, with files replaced whole. What's still pending is saved when the app quits, or
  when the page is hidden. `SavedState.saveAll()` saves it on demand.
- Changing the type: text that no longer decodes is moved aside to `<key>.unreadable` and the
  value starts from the default. Use `decodeIfPresent` in `init(from:)` for new properties.
- A struct is simplest. An `@Observable` class also works if its `encode(to:)` reads the
  properties themselves. Synthesized Codable with `_name` keys reads the macro's storage,
  which isn't observed, so changes go unsaved. `UIDemo` saves a
  struct holding `@Observable` items that do this, and keeps the draft text in its model.
- `SavedState.store` is a `StateStore`; replace it (with `MemoryStateStore()` in tests, say)
  before making any `Persistent`, or pass `store:` to one.

### Dates

`LocalDate.today()` gives today's year, month (1...12) and day in the user's time zone, without
Foundation: `localtime_r` natively (honours `TZ`), JavaScript's `Date` in the browser (WASI's C
library has no time zones). `LocalDate` is `Comparable` and prints as ISO 8601 ("2026-12-18").

## Layers and input

An app doesn't relay input or drawing to the things it contains. It registers them as
layers, and they get input, updates and drawing on their own:

```swift
init(context: AppContext) {
    context.addLayer(UILayer(context: context, opaque: false) { hud })  // drawn over the app
}
```

Layers are stacked by `zIndex`, the app itself being at 0: higher values draw later and get the
pointer first, and equal values keep the order they were added in (after the app). So layers
draw over the app by default, and a negative `zIndex` puts one under it (then the app mustn't
clear the frame). The order is global among an app's layers: a parent only places a layer's
rect, so a child can be stacked below its parent.

Each app routes its input like this:

- **Pointer**: to the top layer whose rect contains the point and that wants it there (`Layer.hitTest`). An overlay
  `UILayer` (`opaque: false`) only catches the pointer over interactive nodes or nodes with a
  background, so clicks elsewhere reach the game below. The target gets `pointerEnter` and
  `pointerExit` as the pointer comes and goes, for hover highlights. A press captures the pointer
  for its target until the last button is released, so drags keep going outside it.
- **Scrolling**: to the top layer under the pointer (as for the pointer) that uses it.
- **Keys and text**: to the focused layer, then the ones below it, until one uses them. A key's
  release goes to whoever took its press. Clicking a layer focuses it; before any click, the top
  layer has focus. Layers hear `focusGained` / `focusLost`, also when the window loses focus.
  Forget held keys on `focusLost`.
- **Cut, copy, paste**: Ctrl (or Cmd) with X, C or V arrives as `.edit(.cut)`, `.edit(.copy)` or
  `.edit(.paste(text))`, routed like text, after the key's own `keyDown`. `TextField` handles
  them. Anything else with a selection answers cut and copy with `Clipboard.write(text)`
  (browsers allow that only while handling input).
- **On-screen keyboard**: while the focused layer reports somewhere it takes text
  (`Layer.textInputArea(in:)`, as a `UILayer` does for a focused `TextField`), a phone or
  tablet browser shows its keyboard. An app that edits text itself sets
  `context.textInputArea` to where the text is while it does.

Positions always arrive in the receiver's own coordinates: pixels from the app's top-left corner
for the app, the layer's own coordinates for layers (below), points from a node's top-left corner
for UI nodes.

### Placing layers

A layer covers the whole app by default. Its `placement` (`LayerPlacement`) gives it a rect and
coordinates of its own instead:

- **Rect**: `size` and `offset` are worked out from the parent's size: the parent layer's rect,
  or the app's area (window, page or `AppView`) with no parent. The layer's `anchor` point is put
  on the parent's `pin` point, then moved by `offset`. Pin, anchor and origin are each one of
  nine points: (top, middle, bottom) x (left, center, right).
- **Coordinates**: `origin` is where the layer's (0, 0) lies in its rect, and `scale` is layer
  units per pixel: local = (pixel − origin) × scale, with y down.

A mini-map in the bottom-right corner of a first-person view, with (0, 0) at its middle:

```swift
LayerPlacement(
    size: LayerSize { p in let side = 0.2 * (p.width + p.height) / 2; return Size(width: side, height: side) },
    pin: .bottomRight, offset: LayerOffset(x: -20, y: -20),  // anchor defaults to the pin
    origin: .middleCenter, scale: 10)
```

On a 600 x 400 window its rect is 100 x 100 pixels at (480, 280), and its coordinates run from
(−500, −500) to (500, 500). Clicks outside the rect go to the layers below. What `draw` gets includes
the layer's `LayerGeometry` (rect, `transform` from its units to pixels, `pixelRect` for a scissor).

A layer whose `clipsToRect` is true has its drawing cut to its rect. In render passes of
its own that holds whatever scissor rects it sets, but clears still fill the whole frame, so a
clipped layer shouldn't clear. Layers
don't clip by default; `UILayer` and `SpriteLayer` do. `context.geometry(of:)` gives any
layer's geometry, for converting between layers. A `UILayer` lays its nodes out in its rect, in
points (`UILayer(context:placement:)`).

### How a layer draws

A layer also conforms to a protocol for how it draws, and writes its `draw`:

```swift
final class Dot: Layer, CachedDrawing {
    let cache = DrawCache()

    func draw(_ target: SharedDrawContext) {
        target.canvas.fillCircle(x: 20, y: 20, radius: 10, color: .white)
    }
}
```

- **`CachedDrawing`** draws shapes, text and images on a canvas, in the layer's coordinates. The
  result is kept until `@Observable` state that `draw` read changes, or the layer's size does. If
  `draw` uses anything else that changes, the layer goes stale: `JYNX_CHECK_CACHED=1` finds that.
- **`SharedDrawing`** is the same without keeping anything: `draw` runs in every frame.
  Neighbours in the drawing order that do either are drawn in one render pass, so many small layers are cheap.
- **`PassDrawing`** gets the `GPUFrame`, and records render passes of its own: for custom
  pipelines, depth or offscreen targets.

A layer that only passes on other drawing returns a `DrawStrategy` from `drawing` instead.

### Grouping layers

A `GroupLayer` makes several layers act as one. A root layer sets the group's place and
coordinates, and sublayers go on top of it:

```swift
let panel = GroupLayer(context: context, root: field, sublayers: [caption])
panel.zIndex = 5
context.addLayer(panel)
```

- **Order:** the group takes one place in the stack it's in, by its own `zIndex`. The
  sublayers' `zIndex` values only order them among themselves and the root, which is at 0, so
  a negative one draws under the root. A sublayer at `zIndex` 100 still draws under an app
  layer at 6.
- **Place:** the group's `placement` is the root's. Sublayers are placed in the root's rect, or
  in a sibling or the root with `placement.parent`.
- **Input:** a point belongs to the group where the root or a sublayer takes it, within the
  root's rect. Inside the group, routing works as among the app's layers: the top member that
  takes the pointer gets it, a click focuses a member, and keys go to the focused member, then
  down through the others.
- **Drawing:** each member is cut to its rect if it asks. `clipsToRect` cuts the whole group to
  the root's rect.
- **More:** groups nest, `add` and `remove` change the sublayers, and `context.geometry(of:)`
  finds layers inside groups. A group can be shown as a modal layer, and dismiss buttons in a
  `UILayer` inside it close it. `SpriteDemo`'s panel is a group.

A layer that needs its geometry for input should implement `hitTest(x:y:in:)` and
`handle(_:in:)`. The stack holding it passes the geometry, which `context.geometry(of:)` would
otherwise have to search for.

### Modal layers

A modal layer is registered under a name and stays out of sight until it's shown. While it's up,
it's above every other layer and takes all the input. Nothing below can be clicked or typed into
until it's dismissed.

```swift
context.addModalLayer("pause", UILayer(context: context, opaque: false) {
    VStack(alignment: .center, justify: .center) {
        VStack {
            HStack { Label("Paused"); Spacer(); DismissButton(.cancel) }  // an X
            Slider(value: Binding(settings, \.draftSpeed))
            HStack { Spacer(); DismissButtons() }                         // X and check mark
        }.padding(20).frame(width: 360).background(\.surface, cornerRadius: 12)
    }
})

context.showModalLayer("pause", [.onDemand, .fade, .blur]) { result in
    if result == .ok { settings.speed = settings.draftSpeed }
}
```

- Options:
  - `.onDemand` pauses the app. The app's `update` and its other layers' updates stop, and
    frames are drawn on demand. The earlier frame policy comes back when the modal closes.
    Paused time is left out of the app's `FrameTime`, so a game carries on where it stopped.
  - `.fade` dims what's behind with `context.modalDimColor` (black at 45%).
  - `.blur` blurs it: it's drawn offscreen, scaled down 8x and back up.
  - Both ease in over 0.15 s.
- Results: `ModalResult` is `.ok`, `.cancel` or `.custom("name")`.
  - `DismissButton(.cancel)` (an X) and `DismissButton(.ok)` (a check mark) close the modal
    they're in. `DismissButtons()` is the pair; use `.okDisabled(when:)` to hold OK back.
  - In a `UILayer` shown as a modal, an unused Escape cancels.
  - From anywhere, `context.dismissModalLayer(.cancel)` closes the top modal, and any node can
    call `dismissModal(.ok)`.
  - The completion runs after the modal is gone, so it can show another.
- Stacking: a modal shown while another is up goes on top of it. Only the top one gets input,
  and they close last-shown first. A press that was in progress when a modal opened finishes
  where it started.
- `shownModalLayers`, `isShownAsModal(_:)` and `isPausedByModal` report the state, and
  `removeModalLayer` unregisters one. `SpriteDemo`'s pause menu (Escape) shows them all,
  including a stacked confirmation.

## Apps inside a UI

`AppView` shows an app in the middle of a node layout. The app can't tell: it gets its own
`AppContext` (size, scale, frames), input in its own coordinates, and its own layers.

```swift
HStack {
    Sidebar()
    AppView(SpinningCube.self, in: context).flex()                 // any `App`
    AppView(in: context) { Viewer(context: $0, model: model) }     // or made with other arguments
}
```

- It draws into a texture (`RenderTarget`) the size of the view, which the UI draws like an image.
  So it clips, scrolls and layers with the rest of the UI.
- It keeps its frame policy. A `.continuous` app keeps the window drawing; an `.onDemand` one is
  only redrawn when it needs to be. Its frames stop while the view is hidden or out of the tree.
- It gets the pointer while it is under it (or pressed), and keys once the view is focused (by a
  click or Tab). Keys it doesn't use (`handle` returns false) go back to the UI: Tab moves on,
  Escape leaves. An embedded app's own UI hands Tab back to the outer UI after its last control.
- Types that need more than `init(context:)` conform to `AppContent` (the `App` protocol minus its
  initializer) and are made by the closure.

`AppViewDemo` shows a 3D cube, a sketch pad and an app with its own UI layer side by side.

## User interface

`JynxUI` (re-exported by `Jynx`) is a retained node tree. Build it once; bind it to
`@Observable` models with closures and `Binding`s; it relayouts and redraws itself when they change.
`UILayer` puts it in an app:

```swift
@Observable @MainActor final class Model { var name = ""; var count = 0; var dark = false }

@main struct Demo: App {
    init(context: AppContext) {
        let model = Model()
        let ui = UILayer(context: context) {
            VStack(spacing: 12) {
                Label { "Clicked \(model.count) times" }.font(size: 20)
                HStack {
                    TextField(text: Binding(model, \.name), placeholder: "Name").flex()
                    Button("Click") { model.count += 1 }.disabled { model.name.isEmpty }
                }
            }.padding(20)
        }
        ui.theme = { model.dark ? .dark : .light }
        context.addLayer(ui)
    }
}
```

- Units are points: `AppContext.displayScale` (HiDPI, browser zoom) and `UILayer.zoom` turn
  them into pixels. `ui.autoScale = 0.8` lets a UI that doesn't fit its area shrink, down to
  80%, until it does; past that it stays at 80% and clips.
- Layout: `VStack`/`HStack` (spacing, `alignment`, `justify`), `.flex()`, `Spacer`, `.padding`,
  `.frame(width:height:)`, min/max sizes, `Divider`, `ScrollView` (wheel/touchpad).
- Grids: `Grid(columns:)` lines children up in columns, filling the cells a row at a time.
  Forms, settings, legends and keypads are typical uses. A column is `.auto` (as wide as its
  widest cell), `.fixed(points)` or `.flex(weight)` (a share of what's left). Each can take its
  own `alignment`; rows default to the height of their tallest cell, or take `rows:` tracks.
  `.gridSpan(n)` makes a cell take `n` columns, `Node()` leaves a cell empty, and
  `Grid(equalColumns: 3)` makes a keypad.

  ```swift
  Grid(columns: [.auto(alignment: .end), .flex()]) {
      Label("Name");   TextField(text: Binding(model, \.name))
      Label("Volume"); Slider(value: Binding(model, \.volume))
      Button("Save") { model.save() }.gridSpan(2)
  }
  ```
- Controls: `Label` (static or bound text, wrapping), `Button`, `Toggle` (checkbox or switch),
  `Choice` (one of several options, segmented or radio; bound to an index, a value, or a
  `CaseIterable` enum), `Slider`, `TextField` (the first click or Tab selects everything,
  as does a double-click; drag, Shift-click or Shift with arrows/Home/End to select a range;
  cut, copy and paste; Enter submits), `CanvasView` (custom `Canvas` drawing), `AppView` (another app).
- Changing content: `ForEach` (keyed by id: rows keep their state), `Dynamic` (rebuilds when
  what it reads changes), `.hidden(when:)`, `.disabled(when:)`. The builder itself runs once,
  so a plain `if` inside it is decided at creation.
- Adapting to the space: `SizeSelector { wideLayout(); narrowLayout() }` shows the first option
  that fits the space it is given (so it works inside panels and `AppView`s, not only for the
  window), or picks by breakpoints (`.minWidths([900, 600])`) or a closure (`.custom { size in … }`).
  Sizes are in points. `hysteresis` (16 points of width by default) stops it flickering at a
  boundary. Each option is built once and kept, so switching back restores its state; focus in
  the option being hidden is dropped.
  Options can't share nodes (a node has one parent), so put a node that must not be duplicated,
  such as an `AppView` running an app, in a `Slot(node)` in each option: the slot being laid out
  holds it, so it moves between layouts instead of being rebuilt (see `AppViewDemo`).
- Colours: `.background(\.surface)` and `.foreground(\.mutedText)` take theme colours, which
  follow `UILayer.theme` (`.light`, `.dark`, or your own `Theme`).
- Input: hover, press and click; Tab / Shift-Tab move keyboard focus (scrolling it into
  view), Escape clears it; Space/Enter activate buttons and toggles; arrows move sliders.
  Keys and text the focused node doesn't use go to its parents.
- Write your own controls by subclassing `Node`: override `measureContent`, `layoutChildren`,
  `draw(in:)`, and either the simple input methods (`pointerDown`, `keyDown`, `textInput`, ...)
  or `handle(_:)`, which sees every event (enter/exit, all buttons, key releases).

## Native

```bash
Scripts/run-native.sh HelloTriangle        # or: swift run HelloTriangle
JYNX_FRAME_LIMIT=300 .build/debug/SpinningCube    # quit after 300 drawn frames, print fps
JYNX_RUN_SECONDS=5 .build/debug/ClickCounter      # quit after 5 s, print frames drawn
JYNX_CAPTURE=/tmp/frame.ppm .build/debug/CanvasDemo  # also save the first frame as an image
JYNX_CHECK_CACHED=1 .build/debug/UIDemo           # report cached drawings that are out of date
JYNX_CAPTURE=/tmp/frame.ppm JYNX_CAPTURE_FRAME=30 .build/debug/SpriteDemo  # or frame 30
```

In VSCodium, the Swift extension provides a "Debug HelloTriangle" launch configuration (F5).
Closing the window quits.

### Developer menu (Linux)

Debug builds put a Jynx icon in the system tray. Its **Window size** submenu holds:

- **Free**: a normal resizable window.
- Common phone and tablet screens, at full size: Galaxy S24, iPhone SE, iPhone 15/16,
  Pixel 8, iPhone 15 Pro Max, iPad mini and iPad Air 11".
- **Landscape**: rotates the chosen device.
- **Browser toolbars (approximate)**: takes off the height the device's browser covers with
  its toolbars showing (status bar, address bar, home indicator or navigation bar), for the
  space a web page actually gets. Roughly 190 points on a Face ID iPhone, 120 on an iPhone SE,
  105 on Android and 75 on an iPad; less in landscape. The real figures vary with OS version
  and settings.

Picking a device snaps the window to that size and stops resizing; the title shows the device.
Going back to Free restores the last free size, and maximizes the window again if it was
maximized. The menu is native only. On GNOME you need the AppIndicator extension to see the tray.

```bash
JYNX_DEVICE="iPhone SE" .build/debug/UIDemo          # start at a preset
JYNX_DEVICE="Pixel 8,landscape" .build/debug/UIDemo
JYNX_DEVICE="iPhone 15 / 16,browser" .build/debug/UIDemo  # less the browser's toolbars
JYNX_DEV_MENU=1 .build/release/UIDemo                # force the menu on (0 forces it off)
```

## Browser

```bash
Scripts/build-web.sh HelloTriangle         # -> dist/HelloTriangle/, prints wasm size
Scripts/serve-web.sh HelloTriangle         # http://localhost:8080/
Scripts/run-web.sh HelloTriangle           # both: build, then serve ([release|debug] [port])
```

Web builds use their own build folder (`.build/wasm`), so switching between native and web
doesn't force full rebuilds.

Without changing any browser settings, Chrome and Firefox on Linux use **WebGL2** (they ship
with WebGPU off). Add `?gpu=webgl2` or `?gpu=webgpu` to the page URL to force one; the
browser console shows which is in use ("Jynx: drawing with …"). `window.__jynx.frames` counts
drawn frames, handy for checking that an on-demand app is idle. `?preserve` keeps WebGL2's
drawing buffer so tests can read the canvas (`toDataURL`) while the app idles.

**Typing on phones and tablets.** A canvas can't bring up an on-screen keyboard, so while the
app takes text an invisible `<input>` sits over the text field and has the page's focus. The
browser shows its keyboard for it, and scrolls the page to keep the field in view. What is typed
into the input, including words the keyboard composes and corrects, reaches the app as `text`
events and Backspace presses. This works the same with a physical keyboard, so desktop IMEs and
pasting into a text field work too.

On a phone or tablet, JynxUI2's text fields go further: a layer can describe its text fields
(`Layer.textFields(in:)`), and the browser gets a transparent `<input>` over each, which does the editing.
So long presses, the copy and paste menu and the selection handles work as in any page.

When the user closes the keyboard, the focused layer is told (`Layer.endTextInput()`) and a text
field gives up the focus, so the next tap elsewhere doesn't open it again.

Touches on the canvas all go to the app (`touch-action: none`). The browser doesn't pan or
pinch-zoom the page, and doesn't cancel a drag partway through to do so. The first finger is the
pointer, with `PointerEvent.isTouch` set; others are ignored. `OnScreenKeyboard.isLikely` says
whether the device is used mainly by touch.

### Download size

Most of the wasm is the Swift standard library, not Jynx. The build keeps it down in three ways:

- **No automatic `_StringProcessing`.** Swift normally imports the regex module everywhere,
  and linking it costs about 15% even when nothing uses it, so web builds turn that import off.
  Code that needs it (`String.contains("text")`, `Regex`, splitting on a string) has to say
  `import _StringProcessing` itself, or it won't compile for the web. `contains` with a
  single `Character` doesn't need it.
- **An extra `wasm-opt -Oz` pass** on release builds (about 2% more; needs `binaryen`).
- **Precompressed copies:** release builds also write `<App>.wasm.br` and `.wasm.gz` beside the
  wasm, for a server that can send them with `Content-Encoding`. Brotli shrinks the wasm to
  about a quarter, so serve one of these wherever you can.

### Testing the WebGPU path in Chrome on this machine

Turn WebGPU on with flags. On this laptop (Intel UHD 630 + NVIDIA RTX 2080 hybrid graphics)
it must also run on the Intel GPU, or Chrome loses the device after the first frames
("Requested allocation size … is smaller than the image requires"). That happens with a plain
JavaScript WebGPU page too; it isn't Jynx.

```bash
google-chrome --enable-unsafe-webgpu --enable-features=Vulkan --use-webgpu-power-preference=force-low-power
```
