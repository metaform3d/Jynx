# Design issues

Open questions about Jynx's design: places where the current abstraction works but may be
the wrong one. Each entry says what the problem is, what exists today, and the options.
Move an entry to **Resolved** (with the decision and commit) once it's settled.

## Open

### Problems found using the JynxUI2 demos

*Raised 2026-12-25, from the first manual tests.*

**No solution yet:** UIDemo is unusable in a very short window.

**Accepted:** in Firefox, the bottom of UI2CalendarDemo jitters by a pixel while the window's height is
being dragged. Chrome is smooth with the same code.

### Styles don't say enough for general rules, such as a minimum size for touch

*Raised 2026-12-26, from making the calendar's days large enough for a finger.*

Touch shouldn't need to be a special case. That it does shows that styles hold too little meaning: a
general rule, like "anything that can be pressed is at least 44 points", has nothing to work on. Keeping an
app's style constants in one place is good, but each app having its own strategy for its UI is not.

**Today:** a tag is only a name, and a `StyleSheet` maps each one to constants. `addForTouch` adds other
constants for touch. JynxUI2 does this for its own controls, but an app must do it again for each of its
own tags: the calendar has touch sizes for `.day`, `.bar`, `.month` and `.margin`. Forgetting one gives no warning.
The sheet doesn't know what can be pressed, though the layout does: it is any element whose layer
takes the pointer.

**Options:**

1. **Rules about what an element is,** not only what it is called. The layout tells the sheet that an
   element is interactive, and one rule for the device sets the smallest area for all of those. Which size gives
   way when there isn't room (seven days across a phone) has to be decided somewhere.
2. **Separate the area that takes a press from what is drawn.** The smallest area could then go into the gaps
   around a small control, and its look needn't change. Neighbours' areas mustn't overlap.
3. **Sizes by role instead of numbers:** "control height", "space between controls", "edge of a page". The
   platform or theme gives the values, so an app rarely writes any, and touch is another set of values.

They could be combined: 3 for ordinary sizes, with 1 or 2 as a guarantee.

**To decide:** which meanings an element's style should have, and which rules a sheet can make from them.
`addForTouch` should then go. See steps 13 and 18 in Sources/JynxUI2/DESIGN.md.

### A workaround for SDL's early mouse release on GNOME

*Raised 2026-12-25, from dragging a list row out of the window.*

On GNOME with Wayland, SDL (3.4.2, and its main branch on that date) reports a held mouse button as released
when the pointer reaches the edge of the window: [SDL issue 16592](https://github.com/libsdl-org/SDL/issues/16592).
Browsers aren't affected.

**Today:** `WaylandMouse` listens to the Wayland pointer itself, with a little C in `CJynxWayland`, and holds
back a release that isn't real. While the pointer is over the title bar, there are no moves.

**To decide:** remove both when SDL is fixed and Ubuntu has that version.

### UI trees are built once, but look like SwiftUI

*Raised 2026-12-20, from Habit's month dialog.*

JynxUI's builder syntax (`VStack { Label(...); Button(...) }`) looks like SwiftUI, but it
runs differently. A SwiftUI `body` is re-evaluated when observed state changes, so the
tree's structure follows the state. A JynxUI tree is built once, when its builder runs.
After that:

- **What updates:** closures the tree reads during layout or drawing (`Label { model.x }`,
  `.disabled { ... }`, `UILayer.theme`, `UILayer.zoom`). `UIRoot.layout` runs inside
  `withObservationTracking`, so a change to anything those closures read marks the layout
  dirty.
- **What doesn't:** values passed as plain arguments (`Label(model.x)`), and the structure
  (which nodes exist, how many rows). Code like `monthLayout.ui()` that builds nodes from
  state runs once.

So SwiftUI habits give the wrong result, and the code gives no warning: the UI just
stays as it was built.

**Today:** `addModalLayer(_:make:)` (ModalLayers.swift) builds a modal's layer each time
it's shown. It works for dialogs that read state when they open, but nothing else can
rebuild a tree. It patches modals; it doesn't fix the model.

**Options:**

1. **A rebuilding node:** something like `Dynamic { ... }`, whose builder runs inside
   observation tracking and runs again, through `setChildren`, when what it read changes.
   It's contained and opt-in. It needs to decide what keeps its state across a rebuild:
   `setChildren` keeps a node only if it's the same instance, and a builder makes new
   ones. That suggests identity (`id:`), as in SwiftUI's `ForEach`.
2. **Make the difference obvious instead of hiding it:** move away from SwiftUI-like
   naming and syntax, or have plain-value initialisers warn when they're given values
   read from `@Observable` state, so nobody expects re-evaluation.
3. **Go fully SwiftUI-like:** views are values, `body` is re-evaluated, and a diffing step
   keeps the retained nodes. It's the most familiar model, and by far the biggest change
   to Node and UIRoot.
4. **Keep both:** retained nodes stay as the base layer, and (1) or (3) sits on top for
   code that wants the SwiftUI model.

**In progress (2026-12-21):** a replacement node system is being explored on the
`ui-node-redesign` branch; see Sources/JynxUI2/DESIGN.md.

**To decide:** which model the library aims for. Once that's settled, decide whether
`addModalLayer(_:make:)` stays or is replaced.

### Shapes have no size of their own, unlike SwiftUI's

*Raised 2026-12-20, with the shape and image nodes (Shapes.swift).*

In SwiftUI a shape takes all the space it's offered, so `Circle()` alone fills its
container. In JynxUI a `Shape` has no size of its own (like an empty `Node`): it gets
its size from `.frame`, from `.flex()`, or from its children (`Capsule { Label(...) }`).
In a stack, a bare `Circle()` gets no space at all, and nothing warns about it.

**Why it's this way:** JynxUI's stacks measure each child against the remaining space.
A shape that claimed all of it would push its siblings out, and there's no SwiftUI-style
negotiation to share that space.

**Options:**

1. **Keep it,** and document it (the current state).
2. **Make shapes flexible by default** (`flex = 1`, as `Spacer` is), so they share
   leftover space in a stack. That's closer to SwiftUI, but a shape used as a badge
   around a label would then stretch unless given `.flex(0)`.
3. **Warn in debug builds** when a shape with no fixed size and no children gets a zero
   frame.

### Sounds are decoded whole, with no streaming

*Raised 2026-12-20, with JynxAudio.*

`Assets.sound` decodes the whole file into memory before anything plays. Natively that's
32-bit float PCM: a three-minute stereo song is about 60 MB, and decoding it holds up the
main actor for a moment. In the browser, `decodeAudioData` does the same in its own memory.
It's fine for effects and short loops, but heavy for music.

**Options:**

1. **Keep it,** and say "use short loops for music" (the current state).
2. **Stream natively:** keep the Ogg Vorbis bytes and decode them a block at a time on the
   audio thread (stb_vorbis supports that). In the browser, stream through an
   `<audio>` element and `MediaElementAudioSourceNode`, which bring their own timing and
   seeking behaviour.
3. **Store 16-bit samples** natively: half the memory, with no change to the API.

### One `Audio` for the whole process

*Raised 2026-12-20, with JynxAudio.*

`context.audio` is `Audio.shared`. An app embedded with `AppView` shares the host's groups,
so turning the host's `effects` down turns the embedded app's down too. That's right for a
settings screen. It's wrong if the host wants to mute or quieten one embedded app. Pausing
isn't connected either: an `.onDemand` modal stops the app's `update`, but its sounds keep
playing unless the app pauses a group itself.

**Options:**

1. **Keep it shared** (the current state), and leave pausing to the app (`AudioGroup.isPaused`
   in the modal's show/dismiss code).
2. **A group per `AppContext`:** each context gets its own group inside the parent's, and
   `play` defaults into it. A host could then set an embedded app's volume, and pausing
   modals could pause that group.

### Volume is linear amplitude

*Raised 2026-12-20, with JynxAudio.*

`volume` (on players and groups) multiplies the samples, as Web Audio's gain does. Hearing
is roughly logarithmic, so a slider bound to it does little over most of its travel and
then drops away near 0. Games usually map sliders through a curve or decibels.

**Options:**

1. **Keep it linear** (the current state), and leave the curve to the app.
2. **Add helpers:** a `decibels` property beside `volume`, or a `perceptualVolume` (a
   squared or cubed curve) for settings sliders.

### Path fills ignore holes

*Raised 2026-12-21, while evaluating LCommon.*

`Canvas.fill` triangulates each subpath on its own (ear clipping in Tessellation.swift), so a
path with an inner subpath (the hole in an "O", a ring) draws the inner subpath filled on top,
not cut out. There is no fill rule.

**Today:** Swift_Common has a triangulator that handles holes. It hasn't been ported to LCommon
yet. LCommon's current `decomposeConvexSubloops` isn't a fit: it's internal, traps on input it
can't decompose, and handles no holes.

**Options:**

1. **Port Swift_Common's triangulator** to LCommon or CommonCore, and use it from Jynx2D.
   CommonCore keeps Jynx free of LCommon. It must never trap on arbitrary paths, and has to
   be fast enough to run every frame.
2. **Even-odd / non-zero fill in Jynx2D itself:** group subpaths into outer outlines and
   holes, then bridge each hole into its outline before ear clipping.

**To decide:** where the triangulator lives, and which fill rule `Canvas.fill` uses by
default (the HTML canvas uses non-zero).

### CommonCore is referenced by path

*Raised 2026-12-21.*

Jynx and LCommon depend on CommonCore by path (`../CommonCore`), so anyone cloning them has to
check CommonCore out next to them. That's fine while the packages are only built locally, and it
keeps edits to CommonCore live in the other packages.

**When it starts being used by remote users:** switch Jynx and LCommon to the GitHub URL
(`https://github.com/metaform3d/CommonCore.git`, https so it can be cloned without SSH keys),
with a version tag (`from: "0.1.0"`, not `branch:`). Keep their version ranges compatible.
For local work across packages after that, use `swift package edit CommonCore --path ../CommonCore`
instead of path dependencies, because path and URL references to the same package conflict.

## Resolved

### Building on LCommon

*Raised 2026-12-21. Resolved 2026-12-21: option 4.*

LCommon and JynxCore both had a `Mat4` (an ambiguity error in apps importing both, such as
Habit) and separate color types. The shared math moved down into a new sister package,
**CommonCore**, which both depend on and re-export: maths, vector helpers and the `Vec`
aliases, `Mat3`/`Mat4`/`Quat`, `Color` and `ColorF` (which convert into each other), and
`JSON`. Jynx doesn't depend on LCommon, so LCommon's meshes and the rest stay out of Jynx's
wasm (CommonCore added about 15 KB to SpinningCube).

Decisions made along the way:

- `Mat4` is LCommon's (the superset), made `BitwiseCopyable`. `lookAt` takes `up`
  defaulting to +Y and never fails: when `up` is parallel to the view it picks a
  perpendicular, and when `eye == target` it only translates.
- Both vector styles stay: methods (`a.dot(b)`, `v.normalized()` returning an optional) and
  Jynx's free functions (`dot(a, b)`, `normalize(v)`), now for `Vec2` too.
- `Color` stays as Jynx had it (Double, Hashable, CSS-valued constants) and gains
  `mixed(with:_:)` and `init(hue:saturation:value:)`. `ColorF` is unchanged.

Polygon filling with holes is still open: see "Path fills ignore holes".
