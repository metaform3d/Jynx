# JynxUI2: exploring a simpler UI system

A replacement for JynxUI's node system, designed in small steps. JynxUI stays as it is, and
the examples and Habit keep using it, until this is good enough to switch.

**Goals**

1. You can tell what updates, and when, by reading the code that builds the UI.
2. One way for things to change, not several.
3. Fewer features is fine.

## Step 1: what's hard to follow today

The code below all looks alike, but follows different rules:

| You write | When it updates |
|---|---|
| `Label(model.title)` | Never |
| `Label { model.title }` | Re-read before each layout; a change lays out the whole tree again |
| `Toggle(isOn: Binding(...))`, `CanvasView { }` | Re-read at each draw; a change only redraws |
| `if model.x { ... }`, `for` in a `VStack { }` | Never |
| the same `if` or `for` in a `Dynamic { }` | Children are rebuilt, losing focus and scroll position |
| `ForEach({ model.items }) { item in ... }` | The list of ids updates; the contents of an existing row don't |
| `.hidden(when: { })`, `.disabled(when: { })` | Before each layout |
| `node.spacing = 4` on a stack | Lays out again |
| `node.padding = 4` on any node | No update: only the `.padding(4)` modifier asks for one |

Two causes:

- **A braces expression can mean "run once" or "run again".** Only the declaration of the
  thing being called says which. Mistakes are silent: the UI just goes stale.
- **A node is two things at once:** the description of what should be on screen, and the live
  object holding frame, hover, focus and scroll position. Rebuilding the description destroys
  the live state, so the system avoids rebuilding, and each kind of change needs its own
  mechanism instead.

It shows in real code. Habit's `DOYButton` checks `doyToday < index` once, when it is built,
while `FullMonthButton` checks the same thing at each draw. If `doyToday` changed while the app
was running, one would follow and the other wouldn't.

## Decided

*2026-12-21*

1. **Layout and the live UI are separate.** The live UI is a tree of layers (Jynx's `Layer`);
   its leaves are containers and controls. Layout is a process that says where they go.
2. **Controls work alone.** Each is wired to its bound properties and reacts to changes in them
   locally. It doesn't tell a parent, and never causes a layout.
3. **Style comes from which control layers the layout emits**, so an app can have its own.
4. **Relayout happens for stated reasons only:** implicitly for size changes, and for the model
   values that the layout's creator lists. Nothing else.
5. **Protocols, not class inheritance.** Find the smallest useful units, give each a type, and
   compose them. Composite types are structs that refer to protocols.

Considered instead: assigning every change in one update block, describing the whole UI again on
each change, and immediate mode.

## Step 2: a boolean control

| Type | Its one job |
|---|---|
| `ClickTracker` (struct) | Pointer events in, "that was a click" out |
| `BooleanLook` (protocol) | Draw on/off and pressed, in a rect |
| `BooleanControl` (a `Layer`) | Joins the two to a `Binding<Bool>` |

It redraws when something it read while drawing changes: the bound value, its press state, or
its placement. All three go through the same `@Observable` tracking, which Jynx already does
around drawing. (A change redraws the app's whole frame, as everywhere in Jynx.)

Left out for now: hover, keyboard and focus, disabled, a label. `Binding`, `Size` and `Rect`
helpers are borrowed from JynxUI.

Known cost: each control records its own render pass, even when controls share a `Canvas`.
With hundreds of controls (Habit has about 365) that needs measuring.

## Step 3: the layout protocol (proposed)

    protocol Layout {
        func arrange(in space: Size) -> Arrangement   // a size, and [(layer, rect)]
    }

One method, not the usual measure-then-place pair:

- A layout's size and its contents' positions can't disagree, since they are one answer.
- It is pure: nothing moves until someone applies the result. So trying an option and dropping
  it is free, and "use the narrow version if the wide one doesn't fit" is an ordinary layout.
- It tests without a GPU or a window.

Limits: `space` is an upper bound, so a parent can't say "be exactly this wide". Stretching
children to the widest sibling means asking twice, and nested, that multiplies. If it matters,
the fix is a minimum size beside the maximum.

The trial layouts (fixed size, column, first that fits) are in Tests/JynxUI2Tests/LayoutTests.swift.

## Open

- **Who makes the layers?** Either they are made once and layouts refer to them, or each layout
  run makes them. `Arrangement` works with both, but new layers on each run would lose their
  press state, focus and scroll position unless matched to the old ones by an id.
- How the creator lists the model values that trigger a relayout.
- How an arrangement is applied: `Layer.placement` is read-only in the protocol.
