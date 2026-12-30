# Jynx

Swift apps and games that run natively on Linux (SDL3 + wgpu-native/Vulkan) and in the
browser (WebAssembly; WebGPU when available, otherwise WebGL2) from the same source.

## Layout

| Path | What |
|---|---|
| `Sources/JynxCore` | Platform-free basics: `FrameScheduler`, input events, `AppConfig`, number formatting (`formatted(decimals:)`, `percent()`, `counted(_:)`). No Foundation. Re-exports the C library for `sin`, `cos`..., and CommonCore: vectors (`Vec2`/`Vec3`/`Vec4`), `Mat3`/`Mat4`/`Quat`, `Color`/`ColorF`, `JSON` (Codable), `Random`, `AnimationCurve` easing. |
| `Sources/JynxGPU` | WebGPU-shaped GPU API, held to what WebGL2 can do. `Native/` = wgpu-native; `Web/` = WebGPU or WebGL2, picked at startup. |
| `Sources/JynxUI` | User interfaces, on top of `Jynx`: `Layout`, `UIElement`, controls, lists, style sheets, dialogs. Driven by `@Observable` models. |
| `Sources/Jynx2D` | Immediate-mode 2D: `Canvas` (shapes, paths, images, sprites, text), `Sprite`, `Image` (PNG/JPEG decoding), `Font`, `Path`, `Transform2D`. |
| `Sources/JynxAudio` | Sound: `Audio` (output), `Sound` (decoded files, samples), `Tone`, `SoundPlayer`, `AudioGroup`, `Envelope` (ADSR). Natively SDL3 audio with a Swift `Mixer`; in the browser, Web Audio nodes. |
| `Sources/CJynxAudio` | stb_vorbis v1.25 (public domain / MIT): Ogg Vorbis decoding, native builds only. |
| `Sources/CJynxText` | stb_truetype (public domain) and the built-in font: Noto Sans, subset, SIL OFL 1.1 (`OFL.txt`). |
| `Sources/CJynxImage` | stb_image v2.34 (public domain / MIT), PNG and JPEG only. |
| `Plugins/JynxShaders`, `Sources/JynxShaderTool` | Build plugin: each `.wgsl` file becomes `ShaderSource.<name>`, with GLSL for WebGL2 made by naga. |
| `Sources/Jynx` | `App` protocol, layers and input routing (`Layer`, `AppView`), and the run loops: `Platform/SDLRunner.swift` (native), `Platform/WebRunner.swift` (browser), `Platform/SDLMainExecutor.swift` (main-actor tasks natively). |
| `Sources/CWGPU`, `Sources/CSDL3` | C module maps for wgpu-native and SDL3. |
| `Examples/` | `HelloTriangle`, `SpinningCube` (continuous, 3D, depth, text overlay), `ClickCounter` (on demand, input, animation, async), `CanvasDemo` (2D drawing and text), `UIDemo` (a to-do list), `ControlsDemo`, `ListDemo`, `CalendarDemo` (smaller UIs), `AppViewDemo` (apps embedded in an adaptive UI), `SpriteDemo` (a sprite sheet loaded from `Assets/`, and a `SpriteLayer`), `AudioDemo` (music and effects from `Assets/`, groups, a keyboard synth with an ADSR envelope). |
| `Tests/` | Unit tests (`swift test`). |
| `Web/index.html` | Page template for browser builds. |
| `Scripts/jynx` | The `jynx` command: builds, runs, serves and deploys the apps of any package that uses Jynx. |

## One-time setup

Jynx depends on [CommonCore](../CommonCore), a sister package shared with LCommon, by path:
check it out next to Jynx (`../CommonCore`).

```bash
sudo apt install libsdl3-dev binaryen brotli
ln -s "$PWD/Scripts/jynx" ~/.local/bin/jynx    # puts the jynx command on your PATH
jynx setup                     # pinned wgpu-native into Vendor/ (checksum-verified)
# naga (WGSL -> GLSL for WebGL2), version matched to wgpu-native 29; needs Rust (rustup.rs):
cargo install naga-cli --version 29.0.4 --locked
```

naga is found on PATH, in `~/.cargo/bin`, or at `$JYNX_NAGA`. Native builds work without it
(with a warning); web builds require it.

The WebAssembly Swift SDK must match the toolchain version exactly (`swift --version`, `swift sdk list`).

## The jynx command

`jynx` works on the package the current folder is in, whether that is Jynx itself or an app that
depends on it, so apps need no scripts of their own.

```bash
jynx                           # list the package's apps (same as jynx info)
jynx run -b UIDemo             # build and run natively
jynx install -b UIDemo         # add it to the desktop's app list, with its icon
jynx web -b UIDemo ListDemo    # build for the browser, into dist/<target>/
jynx host -b UIDemo            # the same, then serve it on http://localhost:8080/
jynx vercel -b UIDemo          # the same, then upload it to Vercel
jynx web -b -r                 # every app of every Jynx package in this folder and below
```

- `-b` builds first. Without it, `run` and `web` use the last build, and `host` and `vercel` use
  what is in `dist/`.
- `-c debug` or `-c release` picks the build: `run` uses debug unless told, the others release.
- `-r` works with `info`, `web` and `vercel`.
- `install` writes `~/.local/share/applications/<program>.desktop`, which runs the build where it is,
  in `.build/`. So a new build of the same kind updates the installed app, and deleting `.build/` or
  moving the package breaks it until you install again. To uninstall, delete the `.desktop` file.
- The target can be left out when the package has only one app.
- `jynx run UIDemo -- <arguments>` passes arguments to the app.

An app's package needs JavaScriptKit among its own dependencies to build for the web, because
SwiftPM only offers a package the plugins of its direct dependencies. `jynx` says what to add.

`jynx vercel -j my-project` uploads to that Vercel project. Without `-j`, the project comes from a
comment in Package.swift:

```swift
// vercel: my-project
.executableTarget(name: "MyApp", dependencies: [...]),
```

Inside a target, on its last line or on the line above it, the comment is for that target. Anywhere
else, such as near the top of the file, it is for every target without one. Targets that share a
project replace each other there, so they can only be uploaded one at a time.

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
in the texture's pixels, `pivotX`/`pivotY` the pivot as a fraction of its width and height
(0.5, 0.5 is the middle), `scale` a default size,
`stepX`/`stepY` the distance from one column or row to the next (gaps allowed), and `columns`
how many sprites a row holds. Sprite `i` is at column `i % columns`, row `i / columns`. Use
`filter: .nearest` for pixel art.

```swift
let hero = Sprite(texture: sheet, rect: Rect(x: 0, y: 0, width: 32, height: 32),
                  pivotX: 0.5, pivotY: 1, columns: 8)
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
let field = SpriteLayer<Int, Drift>(context: context, placement: AnchoredPlacement(origin: .middleCenter))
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
browser they are fetched from `assets/`, which `jynx web` fills from the product's
`Assets` folder. Loading is `async` because the browser only fetches that way; keep loaded
things in an `@Observable` model and the frame after loading draws them.

### Icon

An app's icon is `icon.png` in its `Assets` folder: a square PNG, 512x512, transparent where it
should be. No other sizes or formats are needed, and no code. It is found like any other asset, in the
`Assets` folder next to the file that makes the `AppConfig`.

- **Browser:** `jynx web` links it from the page, for the tab, bookmarks and the iPhone's "Add to
  Home Screen". A page of your own that already has a `<link rel="icon">` is left alone. iPhones don't
  do transparency: they fill it in with a colour of their own, usually black.
- **Linux:** it is the window's icon on X11, and on Wayland desktops that let programs set one
  (`xdg_toplevel_icon_v1`, which KDE has). GNOME on Wayland doesn't. It only takes icons from a
  `.desktop` file, which `jynx install` writes.

### Dropping files

An app or a layer takes files dropped on it by also being a `FileDropTarget`:

```swift
extension Viewer: FileDropTarget {
    var droppableFiles: [FileType] { [.image, FileType(extensions: ["obj"])] }

    // The rest is optional, except filesDropped.
    func canDropFiles(at drag: FileDrag) -> Bool { board.contains(x: drag.x, y: drag.y) }
    func fileDragChanged(_ drag: FileDrag?) { model.isDropPending = drag != nil }  // to show where they'd go

    func filesDropped(_ files: [DroppedFile], at drag: FileDrag) {
        Task { model.picture = try? await files[0].image(context.gpu) }  // or data(), text(), sound()
    }
    func filesRefused(_ files: [DroppedFile]) { model.message = "\(files[0].name) isn't a picture" }
}
```

Positions are in the target's own coordinates. A drag goes through layers that don't take it to
those below, and to the app last. It also reaches targets inside groups, UIs and embedded apps.
A modal keeps it from everything under it. CanvasDemo takes images.

What differs between the platforms:

| | Native (Linux) | Browser |
|---|---|---|
| Known during the drag | only the position | also how many files, and their MIME types (`FileDrag.mimeTypes`); Safari may say nothing |
| Wrong type | looks droppable, then `filesRefused` | refused during the drag, by the pointer, if the type is known |
| `canDropFiles` says no | no feedback from the app, but the pointer doesn't show it | the pointer shows it |
| `DroppedFile.path` | the file's path | nil: browsers don't tell |
| Dragged text | looks like files until it is dropped, then ignored | ignored |

File names are never known before the drop. Folders are refused on both. `data()` reads the whole
file into memory, which in the browser is limited by wasm's 4 GB at most, so check `size` first.
A drop doesn't count as a click for the browser's rule that sound needs one first. Phones have
nothing to drag files from, so give them another way to pick a file.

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

`update` gets a `FrameTime`. Advance animations and simulations by `time.step`, not `time.delta`:

- `delta` is the time since the last frame, whatever happened in between. In an `.onDemand` app that
  can be minutes.
- `isContinuous` says whether it is an ordinary time from one frame to the next. It is when
  frames have been coming all along, because of `.continuous` or a held animation token. It isn't on the
  first such frame, on frames drawn on demand, or after a pause: a modal that stopped the app,
  a hidden browser tab, an embedded app that was out of sight, or any gap over
  0.25 s (`FrameTime.longestStep`).
- `step` is `delta` if `isContinuous`, otherwise 0. So an animation starts, and goes on after a pause,
  from where it was, without a jump. Asking for each next frame with `requestFrame()` doesn't
  count as continuous: hold a token.

### Mistakes in API use

Jynx is as forgiving as it can be, but some mistakes stop something expected from happening, and
they're confusing to track down from their effects:
- showing a modal layer under a name that was never added, or using one layer both ways;
- a layer whose `parentLayer` isn't one of the app's layers, or leads back to itself;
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
Layout(settings, .slider(\.volume))                          // and it can be a UI's model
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

### Keeping data in the user's account

localStorage belongs to one browser and is lost when its data is cleared. A `UserStore` is a store the
user can choose to keep in their own Google Drive or iCloud, for data that matters to them. Leave
settings of the device, such as window sizes, in the ordinary store.

```swift
let userStore = UserStore(services: [
    .google(clientID: "....apps.googleusercontent.com"),
    .iCloud(container: "iCloud.com.example.app", apiToken: "...", environment: .production),
])
let tasks = Persistent("tasks", store: userStore, default: Tasks())

context.showUserStoreDialog(userStore)  // in JynxUI: where the user chooses, signs in, and moves back
```

It starts in the ordinary store under the same keys, so values saved before an app used `UserStore` carry
over. The services work only in the browser; natively it stays the ordinary store. `UIDemo` uses it once
[Services.swift](Examples/UIDemo/Services.swift) has IDs.

- **The app always works with the copy on the device**, so it starts at once and works offline. Changes are
  sent about 2 seconds later, and news is fetched after signing in and on returning to the page. A value
  changed by another device changes by itself, like any change to a `Persistent`.
- **Signing in** happens in Google's or Apple's window. The app gets a token that reaches only its own hidden
  data, not the user's files, and keeps it until the tab is closed. Google's lasts an hour, and renewing it takes a
  click. Show something that opens the dialog while `userStore.needsAttention`; changes wait on the device.
- **Conflicts**: if a value was changed on both sides, the user picks one in the dialog. The other stays on the
  device under `<key>.replaced`. Nothing is merged inside a value, so use several keys for separate things.
- **Moving** takes everything along. The copy in the old service stays until the user presses "Delete that copy",
  because their other devices may still use it.
- **Limits**: iCloud takes up to 1 MB in all. Google's and Apple's scripts load only when the dialog is opened, or
  when the service is in use.
- **Without the dialog**: `prepare()`, then `use(_:)` from a click, `resolve(keeping:)`, `deleteLeftover()`, and
  `place`, `status` and `notice`, which are observable.

**Setting up Google**, in the [Cloud console](https://console.cloud.google.com/):

1. Make a project and enable the Google Drive API.
2. Set up the consent screen for external users, with the scope `.../auth/drive.appdata`. While it is in
   testing, only the test users you list can sign in.
3. Make an OAuth client ID of type "Web application". Under "Authorized JavaScript origins" list every
   address the app is served from, including `http://localhost:8080` and `http://localhost` for `jynx host`.

**Setting up iCloud**, in the [CloudKit console](https://icloud.developer.apple.com/) (needs an Apple Developer account):

1. Make a container for the app.
2. In its development schema, add a record type `JynxUserStore` with a field `text` of type String. Deploy the
   schema to production before using `environment: .production`.
3. Make an API token for each environment, with sign-in by "Post Message", and allow the addresses the app is served from.

The client ID and API token aren't secret: anyone can read them in the page. The lists of
allowed addresses are what stops other sites from using them.

### Dates

`LocalDate.today()` gives today's year, month (1...12) and day in the user's time zone, without
Foundation: `localtime_r` natively (honours `TZ`), JavaScript's `Date` in the browser (WASI's C
library has no time zones). `LocalDate` is `Comparable` and prints as ISO 8601 ("2026-12-18").

## Layers and input

An app doesn't relay input or drawing to the things it contains. It registers them as
layers, and they get input, updates and drawing on their own:

```swift
init(context: AppContext) {
    context.addLayer(MiniMap(world))  // drawn over the app
    hud.show(in: context)             // so is a UI: a JynxUI `Layout`
}
```

Layers are stacked by `zIndex`, the app itself being at 0: higher values draw later and get the
pointer first, and equal values keep the order they were added in (after the app). So layers
draw over the app by default, and a negative `zIndex` puts one under it (then the app mustn't
clear the frame). The order is global among an app's layers: a parent only places a layer's
rect, so a child can be stacked below its parent.

Each app routes its input like this:

- **Pointer**: to the top layer whose rect contains the point and that wants it there (`Layer.hitTest`). A UI
  only catches the pointer over its controls and over boxes with a fill, so clicks elsewhere reach
  the game below. The target gets `pointerEnter` and
  `pointerExit` as the pointer comes and goes, for hover highlights. A press captures the pointer
  for its target until the last button is released, so drags keep going outside it.
- **Scrolling**: to the top layer under the pointer (as for the pointer) that uses it.
- **Keys and text**: to the focused layer, then the ones below it, until one uses them. A key's
  release goes to whoever took its press. While it is held, `keyDown` comes again and again
  with `isRepeat` true: `case .keyDown(.space, isRepeat: false)` matches only the press itself.
  Clicking a layer focuses it; before any click, the top layer has focus. Layers hear
  `focusGained` / `focusLost`, also when the window loses focus. Forget held keys on
  `focusLost`, or let Jynx follow them: see "Held keys".
- **Cut, copy, paste**: Ctrl (or Cmd) with X, C or V arrives as `.edit(.cut)`, `.edit(.copy)` or
  `.edit(.paste(text))`, routed like text, after the key's own `keyDown`. Text fields handle
  them. Anything else with a selection answers cut and copy with `Clipboard.write(text)`
  (browsers allow that only while handling input).
- **Dragged files**: to the top layer under them (as for the pointer) that takes them: see
  "Dropping files".
- **On-screen keyboard**: while the focused layer reports somewhere it takes text
  (`Layer.textInputArea(in:)`, as a UI does for a focused text field), a phone or
  tablet browser shows its keyboard. An app that edits text itself sets
  `context.textInputArea` to where the text is while it does.

Positions always arrive in the receiver's own coordinates: pixels from the app's top-left corner
for the app, the layer's own coordinates for layers (below), which for a control in a UI are
points from its top-left corner.

### Held keys

For controls that act for as long as a key is down, ask the context to follow the keys, and read
which are held in `update`. Several keys make an `OptionSet` that the app defines:

```swift
struct Controls: OptionSet {
    let rawValue: Int
    static let left = Controls(rawValue: 1), right = Controls(rawValue: 2), fire = Controls(rawValue: 4)
}

init(context: AppContext) {
    controls = context.keyOptions([.arrowLeft: Controls.left, .arrowRight: .right, .space: .fire])
    shift = context.keyState(.shiftLeft, .shiftRight)  // any of these
}

mutating func update(_ time: FrameTime) {
    if controls.current.contains(.left) { x -= (shift.isDown ? 500 : 200) * time.step }
}
```

- They follow the keys for as long as the app keeps them, and are `@Observable`: an `.onDemand`
  app that reads one in `draw` is drawn again when it changes.
- The app counts as using those keys. `handle` still gets their events, but can return false.
- Keys used by a layer above, such as a text field, aren't held as far as the app is concerned.
  Nothing is while a modal layer is shown or the app doesn't have the keyboard.
- A quick tap can fall between two frames. For something done once per press, use `keyDown` with `isRepeat: false`.

### Placing layers

A layer covers the whole app by default. Its `placement` gives it a rect and coordinates of its own
instead. The rect is placed in that of its `parentLayer`, or in the app's area (window, page or
`AppView`) if that is nil. An `AnchoredPlacement` does for most layers:

- **Rect**: `size` and `offset` are worked out from the parent's size. The layer's `anchor` point is put
  on the parent's `pin` point, then moved by `offset`. Pin, anchor and origin are each one of
  nine points: (top, middle, bottom) x (left, center, right).
- **Coordinates**: `origin` is where the layer's (0, 0) lies in its rect, and `scale` is layer
  units per pixel: local = (pixel − origin) × scale, with y down.

A mini-map in the bottom-right corner of a first-person view, with (0, 0) at its middle:

```swift
AnchoredPlacement(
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
don't clip by default; a `SpriteLayer` does. `context.geometry(of:)` gives any
layer's geometry, for converting between layers.

Anything else is a `LayerPlacement` of your own: an `@Observable` class with one method, which gets
the parent's rect and returns the layer's rect and transform. This keeps a 1280 x 720 field as big as
fits, in the middle:

```swift
@Observable final class FieldPlacement: LayerPlacement {
    func place(in parent: Rect) -> LayerGeometry {
        let scale = max(1280 / parent.width, 720 / parent.height)  // units per pixel
        return AnchoredPlacement(size: .fixed(width: 1280 / scale, height: 720 / scale),
                                 pin: .middleCenter, scale: scale).place(in: parent)
    }
}
```

- `LayerGeometry(rect:origin:scale:)` makes the result directly, and `LayerGeometry(rect:transform:)`
  takes any `Transform2D`, so a layer's coordinates can also be turned (its rect stays upright).
- Placements are objects, and observed: changing a property of one, or anything `@Observable` that
  `place` reads, draws a frame with the layer in its new place. Keep a reference to an
  `AnchoredPlacement` to move its layer.
- A layer can be its own placement: conform to `LayerPlacement` too, and return `self` from `placement`.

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
  in a sibling or the root with `parentLayer`.
- **Input:** a point belongs to the group where the root or a sublayer takes it, within the
  root's rect. Inside the group, routing works as among the app's layers: the top member that
  takes the pointer gets it, a click focuses a member, and keys go to the focused member, then
  down through the others.
- **Drawing:** each member is cut to its rect if it asks. `clipsToRect` cuts the whole group to
  the root's rect.
- **More:** groups nest, `add` and `remove` change the sublayers, and `context.geometry(of:)`
  finds layers inside groups. A group can be shown as a modal layer. A UI can be in one, as
  `layout.layer(in: context)`. `SpriteDemo`'s panel is a group.

A layer that needs its geometry for input should implement `hitTest(x:y:in:)` and
`handle(_:in:)`. The stack holding it passes the geometry, which `context.geometry(of:)` would
otherwise have to search for.

### Modal layers

A modal layer is registered under a name and stays out of sight until it's shown. While it's up,
it's above every other layer and takes all the input. Nothing below can be clicked or typed into
until it's dismissed. Any `Layer` can be one. This one is a UI:

```swift
context.addModalLayer("pause", Layout(settings, .vStack([
    .hStack([.text("Paused"), .hSpacer(), .dismiss(.cancel)]),  // an X
    .slider(\.draftSpeed),
    .hStack([.dismiss(.cancel), .dismiss(.ok)]).hAlign(.end),   // X and check mark
]).padding(20).frame(width: 360).centered()))

context.showModalLayer("pause", [.onDemand, .fade, .blur]) { result in
    if result == .ok { settings.speed = settings.draftSpeed }
}
```

- Options:
  - `.onDemand` pauses the app. The app's `update` and its other layers' updates stop, and
    frames are drawn on demand. The earlier frame policy comes back when the modal closes.
    Paused time is left out of the app's `FrameTime`, so a game carries on where it stopped.
  - `.fade` dims what's behind with `context.modalDimColor` (black at 45%).
  - `.blur` blurs it: it's drawn offscreen and given a Gaussian blur (sigma about 4 pixels).
  - Both ease in over 0.15 s.
- Results: `ModalResult` is `.ok`, `.cancel` or `.custom("name")`.
  - In a UI, `.dismiss(.cancel)` (an X) and `.dismiss(.ok)` (a check mark) close the modal
    they're in, and `.dismiss("Save", .ok)` has a title. Hold one back with `.enable(\.isValid)`.
  - In a UI shown as a modal, an unused Escape cancels.
  - From anywhere, `context.dismissModalLayer(.cancel)` closes the top modal.
  - The completion runs after the modal is gone, so it can show another.
- Stacking: a modal shown while another is up goes on top of it. Only the top one gets input,
  and they close last-shown first. A press that was in progress when a modal opened finishes
  where it started.
- `shownModalLayers`, `isShownAsModal(_:)` and `isPausedByModal` report the state, and
  `removeModalLayer` unregisters one. `SpriteDemo`'s pause menu (Escape) shows them all,
  including a stacked confirmation.

## Apps inside an app

`AppView` shows another app as a layer. That app can't tell: it gets its own
`AppContext` (size, scale, frames), input in its own coordinates, and its own layers.

```swift
let cube = AppView(SpinningCube.self, in: context)                       // any `App`
let viewer = AppView(in: context) { try Viewer(context: $0, model: model) }  // or made with other arguments

context.addLayer(cube)                       // on its own, where its `placement` says
... .hStack([sidebar, .app(viewer)])         // or in a layout
```

- It draws into a texture (`RenderTarget`) the size of the view, which is drawn like an image.
- It keeps its frame policy. A `.continuous` app keeps the window drawing; an `.onDemand` one is
  only redrawn when it needs to be. While the view isn't drawn, the app's frames stop.
- It gets the pointer while it is under it (or pressed), and keys once the view is focused (by a
  click or Tab). Keys it doesn't use (`handle` returns false) go back to what it is in: in a layout,
  Tab moves on and Escape leaves. An embedded app's own UI hands Tab back after its last control.
- Types that need more than `init(context:)` conform to `AppContent` (the `App` protocol minus its
  initializer) and are made by the closure.

`AppViewDemo` shows a 3D cube, a sketch pad and an app with its own UI side by side.

## User interface

`JynxUI` is a library of its own: add the product to your target and `import JynxUI`. A UI is a
`Layout`: a model, and one expression that describes what is shown.

```swift
@Observable @MainActor final class Model {
    var name = ""
    var count = 0
    var clicks: String { "Clicked \(count) times" }
    var hasName: Bool { !name.isEmpty }
}

@main struct Demo: App {
    let context: AppContext
    let layout: Layout<Model>

    init(context: AppContext) {
        self.context = context
        layout = Layout(Model(), theme: .dark, .vStack(gap: 12, [
            .text(\.clicks),
            .hStack([
                .textField(\.name, placeholder: "Name"),
                .button("Click") { $0.count += 1 }.enable(\.hasName),
            ]),
        ]).padding(20))
        layout.show(in: context)
    }

    func update(_ time: FrameTime) { layout.arrange(filling: context) }
    func draw(_ frame: GPUFrame) { frame.renderPass(clear: Theme.dark.background) { _ in } }
}
```

**What updates.** A plain value (`.text("Name")`) never changes. Whatever does change is a key path
into the model, which has a property for everything the UI needs to know. Only actions are closures, and they
are given the model. When a value that decides something's size changes (a text, `.show`), the next
`arrange` lays out what it affects. Other changes only redraw. Calling `arrange` in every
frame costs nothing if there is no reason for it.

**Elements**

| | |
|---|---|
| Text | `.text("Name")`, `.text(\.status)`: it wraps |
| Controls | `.button("Save") { $0.save() }`, `.toggle(\.isOn)`, `.toggle(\.isOn, look: .switch)`, `.choice([("Small", 0), ("Large", 1)], selection: \.size)`, `.slider(\.volume, in: 0...1, step: 0.1)`, `.textField(\.name) { $0.submit() }` |
| Arranging | `.vStack([...])`, `.hStack([...])`, `.grid(columns: 2, [...])`, `.grid(equalColumns: 7, [...])`, `.hSpacer()`, `.vSpacer()`, `.hDivider()`, `.empty` |
| Parts | `.layout(person, \.leader)`, `.list(row, \.tasks)`, `.firstFitting([wide, narrow])`, `.app(view)` |

**Modifiers**

| | |
|---|---|
| Size | `.frame(width: 200)`, `.hStretch()`, `.keepWidth()`, `.padding(8)`, `.scrolling()` |
| Place | `.hAlign(.end)`, `.vAlign(.center)`, `.centered()` |
| State | `.show(\.hasTasks)`: otherwise it isn't there. `.enable(\.canSave)`: otherwise it is dimmed and takes no input |
| Looks | `.tag(.current)`, `.tag(.done, when: \.isDone)` |
| Keyboard | `.startsFocused()` |

**Units** are points. `arrange(filling:)` uses `AppContext.displayScale` (HiDPI, browser zoom);
`arrange(in:scale:)` takes a rect and a scale of your own, for a UI in part of the window or
a zoom. With `shrinkingTo: 0.8`, a UI that doesn't fit is drawn smaller, down to 80%.

**Layouts for a type of model** describe a part once, for any object of that type. Lists use them for
their rows:

```swift
@Observable @MainActor final class Item {
    var title = ""
    var isDone = false
}

@Observable @MainActor final class Items: ListModel {
    var items: [Item] = []
    var behaviors: ListBehaviors { [.delete, .move] }  // marks and grips beside the rows
    func delete(_ item: Item) { items.remove(item) }
    func move(_ item: Item, to index: Int) { items.move(item, to: index) }
}

let row: UIElement<Item> = .hStack([.toggle(\.isDone), .text(\.title)])
... .list(row, \.tasks).scrolling()
```

**Adapting to the space.** `.firstFitting([wide, medium, narrow])` shows the first version that has the width
it prefers. Each keeps its own state, such as how far it is scrolled.

**Looks** come from a style sheet. A layout says what things are, with tags, and the sheet says how
those look:

```swift
extension StyleTag {
    static let page = StyleTag("page"), title = StyleTag("title")
}

var sheet = StyleSheet(.light)  // a `Theme`: .light, .dark or your own
sheet.add(.page) { $0.padding = EdgeInsets(all: 20); $0.gap.height = 12 }
sheet.add(.title) { $0.text.size = 24 }
sheet.add(.button) { $0.cornerRadius = 12 }  // the controls' own tags can be changed too
sheet.addForTouch(.title) { $0.text.size = 28 }  // on phones and tablets

Layout(model, style: sheet, .vStack(.page, [.text("Tasks", .title), .button("Cancel", .secondary) { _ in }]))
```

`style:` and `theme:` also take a key path, for one that changes: `theme: \.theme`.

**Input.** Tab and Shift-Tab move the keyboard from control to control, scrolling to show them.
Space and Enter press buttons and toggles, and arrows move sliders and choices. The click that gives a text
field the keyboard selects everything, as does a double-click; drag, or hold Shift, to
select a range. A finger scrolls what it is moved on.

**Your own controls.** To draw a button, toggle or list your own way, conform to `ButtonFace`,
`BooleanLook` or `ListLook`. For anything else, write a `PlaceableLayer` and make an element with it:
`UIElement(Box(width: ..., height: ...)) { context in MyLayer(context) }`. Add a static function in an extension of
`UIElement`, and it is used like the built-in ones.

`UIDemo` has most of this. `ControlsDemo` is a short one with layouts in layouts, `ListDemo` has lists,
`CalendarDemo` has hand-drawn buttons and dialogs. [DESIGN.md](Sources/JynxUI/DESIGN.md) says how it works and why.

## Native

```bash
jynx run -b HelloTriangle                  # or: swift run HelloTriangle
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
maximized.

The **Is Touch** submenu says whether the app runs as on a device used with a finger: JynxUI's
controls take their touch sizes (`addForTouch`), dragging with the mouse scrolls as a finger does, and
`OnScreenKeyboard.isLikely` is true.

- **Auto**: on while the window has a phone or tablet size, off when it is Free.
- **Enabled** and **Disabled**: on or off, whatever the window size.

It takes effect at once. The menu is native only. On GNOME you need the AppIndicator extension to see the tray.

```bash
JYNX_DEVICE="iPhone SE" .build/debug/UIDemo          # start at a preset
JYNX_DEVICE="Pixel 8,landscape" .build/debug/UIDemo
JYNX_DEVICE="iPhone 15 / 16,browser" .build/debug/UIDemo  # less the browser's toolbars
JYNX_DEV_MENU=1 .build/release/UIDemo                # force the menu on (0 forces it off)
```

## Browser

```bash
jynx web -b HelloTriangle                  # -> dist/HelloTriangle/, prints wasm size
jynx host HelloTriangle                    # http://localhost:8080/ (-p for another port)
jynx host -b HelloTriangle                 # both: build, then serve
jynx host -b -c debug HelloTriangle        # much quicker to build, much bigger to download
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

On a phone or tablet, JynxUI's text fields go further: a layer can describe its text fields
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
