# Design issues

Open questions about Jynx's design: places where the current abstraction works but may be
the wrong one. Each entry says what the problem is, what exists today, and the options.
Move an entry to **Resolved** (with the decision and commit) once it's settled.

## Open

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

## Resolved

_None yet._
