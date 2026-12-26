# JynxUI2: exploring a simpler UI system

A replacement for JynxUI's node system, designed in small steps. JynxUI stays as it is, and
the examples and Habit keep using it, until this is good enough to switch.

**Goals**

1. You can tell what updates, and when, by reading the code that builds the UI.
2. One way for things to change, not several.
3. Fewer features is fine.

**Where things are**

The top folder has the protocols, and the general code that works with anything conforming to them:

| Files | |
|---|---|
| `UIElement`, `LayerContext` | Describing a UI |
| `Arrangement`, `Extent` | Layout: the protocol, and lengths in one dimension |
| `Style`, `StyleValues`, `StyleSheet` | How things look, by tags |
| `StandardStyle` | The tags JynxUI2 uses itself, and their usual look |
| `PlaceableLayer`, `Looks`, `ListModel` | The other protocols to conform to |
| `Layout`, `Junction` | The live tree and the layout process |
| `HostLayer`, `LayoutLayer`, `Modal`, `KeyboardFocus` | Connecting it to the app's layers and input |
| `ControlState`, `ClickTracker` | Help for writing controls |

The subfolders have what conforms to them, each with its `UIElement` functions:

| Folder | |
|---|---|
| `Arrangements` | Stacks, grids, padding, spacers, sizes and alignment |
| `Graphics` | Text, dividers, and the boxes behind tagged elements |
| `Controls` | Buttons, toggles, choices, sliders and text fields, with their looks |
| `Containers` | Lists and scrolling |

The general code uses two of these itself: `Border`, as the plain wrapper around an element, and
scrolling, whose position `Junction` keeps.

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

## Step 3: layout

*2026-12-23*

| Type | Its one job |
|---|---|
| `Extent`, `Stretch`, `Segment` | One dimension: what an element asks for, how it takes slack, where it went |
| `[Extent]` helpers | The stacking logic, in one place: `stacked`/`divide` along an axis, `overlaid`/`align` across it |
| `Arrangement` (protocol) | Where children go. `Stack`, `Border`, `Box` and `TextFlow` conform |
| `PlaceableLayer` (protocol) | A layer that a layout can place |
| `UIElement` (struct) | The description: an arrangement, children, and optionally a layer |
| `Layout` | The live tree: does the recursion, makes the layers, moves them |

Decided:

- **Widths first, then heights.** All widths are settled before any height is asked for, so
  wrapped text can say how tall it is. An `Arrangement`'s four methods are those steps, in order.
- **An extent is a minimum, a preferred length and a stretch.** Below preferred, siblings all
  shrink the same fraction of the way to their minimums. Above it, the highest stretch rank
  takes the slack, by count.
- **A control and its layout are related by the result.** A composite control's element uses a
  ready-made arrangement for its parts, and its layer is told where they went
  (`placed(size:children:)`), to draw to match. See Controls/Choice.swift.
- **Modifiers are elements.** `.padding(4)` puts a `Border` around the element.
- **One element type, children as array arguments.** Leading-dot syntax gives completion. It
  rules out a result builder: Swift joins a line starting with "." to the line before.
- **Layers are made once** and kept by the tree. A layout only moves them, so they keep their state.

## Step 4: the UI is generic in a model

*2026-12-23*

    Layout(model, .vStack([ .text(\.status), .toggle(\.isOn), .choice([...], selection: \.size).enable(\.canChooseSize) ]))

Decided:

- **A plain value never changes; everything dynamic is a key path into the model.** The person
  describing a UI writes no closures. Display logic is computed properties in an extension of
  the model, where it can be tested without a UI.
- **The key path is the relayout trigger.** One given to something that sizes an element
  (`.text(\.title)`, `UIElement(sizedBy:)`) causes a layout when its value changes. One given
  to a control (`.toggle(\.isOn)`, `.enable(\.canFinish)`) only redraws it.
- **A layer gets a `LayerContext`:** the app, `value(path)` and `binding(path)` for the model, and
  `isEnabled`, which a control reads to draw itself dimmed.

## Step 5: actions, disabled and hidden elements

*2026-12-23*

- **Actions are the one place for a closure.** It gets the model: `.button("Reset") { $0.reset() }`.
- **Disabled input is blocked by the layout, not by controls.** Each element's layer sits in the
  app inside a `HostLayer`, which stops new presses, scrolling, keys and text. A press that began
  while enabled can finish, so controls never see half of one.
- **`.show(\.flag)` takes an element out of the layout:** no space, no gap, no input. Its layers
  and their state are kept. What is inside a hidden element isn't read from the model, so its key
  paths may point at things that don't exist then.
- **Order matters, as each modifier is an element.** `.padding(8).show(\.x)` hides the padding
  too; `.show(\.x).padding(8)` leaves it around nothing.

## Step 6: layouts inside layouts

*2026-12-23*

    let counter = Layout(counterModel, .hStack([...]))
    Layout(mainModel, .vStack([ .text(\.title), .layout(counter).enable(\.isOn) ]))

- **Inside another layout, a layout is a description.** Each place it is used gets its own
  elements and layers, so it can be in several at once. The copies share the model, and nothing
  else: not a press in progress, or (later) focus and scroll position.
- **Key paths start from the model of the layout they are written in.** Modifiers on
  `.layout(counter)` use the outer model, and apply to everything in the inner layout.
- **The live tree has no model type.** Each `Junction` is tied to its own model when it is made,
  so one tree, one layout pass and one set of relayout triggers cover all the models.

## Step 7: layouts for a type of model

*2026-12-23*

    let person: UIElement<Person> = .hStack([ .text(\.name), .toggle(\.isActive) ])
    Layout(team, .vStack([ .layout(person, \.leader), .layout(person, \.deputy) ]))

- **A layout for a type is a `UIElement<Person>`.** `Layout` always has a model, so showing one
  without a model can't be written.
- **When the key path's object changes, the controls stay and show the new one.** Elements look
  their model up each time. Whatever state a control holds itself (later: scroll position) carries over.
- **A press doesn't carry over.** If its model changes, or it is hidden, the press is cancelled,
  so it can't act on an object it didn't start on. The layer sees `pointerExit` and no release.
- **The model can be optional.** While it is nil the layout isn't there, as with `show`.

## Step 8: lists

*2026-12-23*

    let row: UIElement<Todo> = .hStack([ .toggle(\.isDone), .text(\.title) ])
    Layout(model, .vStack([ .list(row, \.tasks) ]))

- **The list is a model object with a protocol,** `ListModel`: its `items`, which `behaviors` the UI
  should offer (`.delete`, `.move`), and a method for each. The UI asks, and the list makes the
  change, or doesn't.
- **Items are model objects too.** They are recognised by identity, so there are no ids to supply.
- **Rows follow their items.** Unlike `.layout(person, \.leader)`, where the controls stay when the
  object changes, a row belongs to one item and moves with it.
- **Rows don't know they are in a list.** The grips and delete marks belong to a layer behind the
  rows, which is told where the rows landed. `ListLook` sets their style.
- **Behaviors are read from the model like anything else,** so a computed property can lock a list.

## Step 9: porting UIDemo

*2026-12-23*

The first real use: Examples/UIDemo is now a JynxUI2 app. What it needed:

- **Text fields.** `LineEditor` is the editing logic, a struct with no layer; `TextFieldLayer` draws
  it and feeds it events. Keyboard focus is the app's own, between layers: clicking a field gives
  it the keyboard, and at the start the last field has it.
- **Themes** (colours in layouts have since given way to style sheets). A colour is a key path into `Theme`, as other values are
  key paths into the model, and an app adds its own colours in an extension of `Theme`. A layout
  is told where its theme is: `Layout(model, theme: \.theme, ...)`. Layouts inside it use the same one.
  When the colour itself depends on the model, a model property says which key path to use.
- **`ControlState`** gathers what every look needs (pressed, enabled, theme).
- **Scrolling** is a modifier, `.scrolling()`. How far is kept by each live copy, not the model.
- **Zoom** is only the `scale` given to `arrange`.

Done differently from the old version: finished tasks are deleted after a question in the page
(`.show(\.isAskingToClear)`), not a modal; the footer has rows that fit a narrow window, where the
old one swapped layouts; and tasks are `@Observable` classes, as list items must be. Old saved
lists still load.

## Step 10: what Habit needs

*2026-12-23*

Everything Habit's UI does can now be built, though Habit itself hasn't been changed.
Examples/UI2CalendarDemo has the same structure, and uses all of this.

| Habit has | JynxUI2 has |
|---|---|
| `SizeSelector` | `.firstFitting([wide, narrow])` |
| `Grid(columns:)`, `Grid(equalColumns:)` | `.grid(columns: 2, ...)`, `.grid(equalColumns: 7, ...)`, `.empty` |
| `autoScale = 0.8` | `layout.arrange(filling: context, shrinkingTo: 0.8)` |
| A `UILayer` as a modal | `context.addModalLayer("name", Layout(...))`, or with a closure that makes one |
| `DismissButton`, `DismissButtons` | `.dismiss(.cancel)`, `.dismiss(.ok).enable(\.isValid)` |
| `Choice` | `.choice([("1", 1), ...], selection: \.count)` |
| `Button` subclasses that draw | A `ButtonFace` struct: `.button(DayFace(day: 5)) { $0.cycle(5) }` |
| `Circle`, `Rectangle`, `.border` | Tags: `fill`, `outline`, and `.empty.tag(.dot)` with a `minSize` |
| `.frame`, `.align`, `.flex` | `.frame`, `.hAlign` / `.vAlign` / `.centered()`, `.hStretch(2)` |
| A closure with an index, `{ i < count }` | A subscript in the key path: `.show(\.[hasGoal: 2])` |

Decided:

- **"Fits" means the width it prefers.** Widths are settled before heights, so a version can't be
  chosen by its height. Text prefers one line, so a version with a long paragraph is rarely chosen.
- **Shrinking comes last.** The arrangement for the full size is tried first, with narrower
  versions and wrapped text. `.keepWidth()` stops something from wrapping.
- **The keyboard belongs to the UI, not to layers.** `KeyboardFocus` knows which control has it;
  the app sees the whole UI as one layer. A control says `acceptsFocus`, and gets keys only while
  it has the keyboard. The ring around it is drawn for it.
- **Clicking a button doesn't take the keyboard from a text field,** so typing can go on. Only
  text takes it with a click; Tab reaches the rest.
- **Nothing has the keyboard at first unless the layout says so,** with `.startsFocused()`.
- **A modal is a `Layout` like any other,** centred by its own elements. Its buttons only say how it
  was closed. What that means is up to whoever showed it, so a form edits a draft model, copied
  back on `.ok`.
- **`ButtonFace` is a struct, not a closure,** as with looks: a style has a name and can be reused.

## Step 11: how layers draw

*2026-12-23*

`Layer` now inherits from `Drawing`, and a layer picks a way of drawing by conforming to its protocol:

| Protocol | What `draw` gets | Cost |
|---|---|---|
| `SharedDrawing` | A `SharedCanvas`, in the layer's coordinates | A share of one render pass |
| `PassDrawing` | The `GPUFrame` | Its own render passes, and splits the shared ones around it |

- **The strategy is an enum holding the function to call,** which each protocol fills in. So what a
  layer says it does and what it does can't differ, and no context has to allow everything.
- **A `SharedCanvas` can only draw.** It is the half of `Canvas` without `render`, the GPU, or a way
  to replace the transform. Whatever a layer does to the transform and clip ends with its `draw`.
- **Groups are taken apart.** A group, or a `HostLayer`, returns its parts (`.parts`), so controls
  share a pass however deeply their layouts are nested.
- **Sharing goes by drawing order,** not by equal `zIndex`. Only a `PassDrawing`, or a modal's fade
  or blur, splits a run.

Measured with 403 layers in UI2CalendarDemo (release, per frame): 14.4 ms before, 6.0 ms after.
Of the 6.0, 2.7 is building shapes and text, which is what caching them could save, and most of
the rest is going through the layers and working out where they are, which it wouldn't.

## Step 12: cached drawing

*2026-12-23*

`CachedDrawing` is a `SharedDrawing` with one more line, `let cache = DrawCache()`. What it drew is
kept as finished triangles, which are copied into the shared pass. All of JynxUI2's controls use it.

- **It draws again when** something observable that it read changes, when its size or scale changes, or
  when the glyph textures are cleared to make room. Moving it only shifts the triangles.
- **It is drawn as if in the frame's corner,** so nothing about its position can get into the cache.
- **The layer owns its cache,** so the two live equally long and nothing has to be looked up.
- **The danger is state that isn't observable:** the layer would go on showing the old drawing. With
  `JYNX_CHECK_CACHED=1` every cached layer is drawn again in each frame, and any that differ are
  reported. The same goes for a `ButtonFace` or another look, as the control's layer caches it.

UI2CalendarDemo per frame, on a CPU at full speed: 14.2 ms at first, 6.0 with shared passes, 3.6 with caching.

## Step 13: style sheets

*2026-12-23*

To replace the numbers in layouts (`gap: 14`, `cornerRadius: 8`) with names for what things are:
`.vStack(.dialog, [...])`.

- **A `StyleTag` is a name, and a `StyleSheet` says what it changes** in a `Style`, a struct with values
  of different types. The change is a function, so it touches only what it mentions, and can adjust
  a value that is there: `.hovered` darkens any fill, whichever tag set it.
- **Tags apply in order, and the last to set a value wins:** first the control's own kind, then those
  written in the layout from left to right, then its states. The order in the sheet doesn't matter,
  except between changes to the same tag.
- **Only `text` passes down** to the elements inside.
- **States can't change sizes.** The sheet ignores it if they do, so hovering never moves anything.
- **No rules that depend on context** ("buttons in a dialog"): tag the button.
- **A variation is a sheet with more added to it,** as for touch, where buttons are larger and farther
  apart. Layouts don't change. `Theme` stays, as the colours a sheet is made from.

In layouts, *2026-12-24*:

- **Any element can have tags:** `.vStack(.page, [...])`, `.text("Tasks", .title)`, or `.tag(...)` after it,
  which also takes a condition: `.tag(.done, when: \.isDone)`. On a stack or grid they are its own, so
  they set its gap. Around anything else there is a box, as with `padding`.
- **`Layout(model, style: .app(.dark), ...)`,** or `style: \.sheet` for one in the model. `theme:` is short
  for a sheet without tags, so layouts without them look as before.
- **Styles are worked out during a layout,** from the outside in, and kept until the next. So a new sheet
  or theme is read by the layout, where a new theme used to redraw only. (Since then, colours alone move nothing: see below.)
- **What the layout says goes before the sheet:** `gap:` and `.padding` are for exceptions.
- **The gap of an untagged stack or grid** is the sheet's `gap`, 8 unless it says otherwise.

Buttons:

- **A button is a tagged box:** `.button("Cancel", .secondary) { ... }` has `.button`, then its other tags. They
  replace `ButtonLook`. A `ButtonFace` still draws one by hand.
- **Every sheet starts with the usual look of `.button`, `.secondary` and the states,** made from its theme.
  Adding to a tag changes it.
- **A layer says which states it is in** (`PlaceableLayer.states`), and they are applied when drawing.
  What is inside it has them too, so a button's title can change colour with it.
- **`.pressed` takes the place of `.hovered`,** so each describes a whole look. `.disabled` comes after both,
  and applies to everything in the disabled part, including the fill of tagged boxes.
- **Touch is a variation of the sheet.** It used to be one that the app made and chose: now see step 18.

The other controls:

- **Each control has a kind,** as a button does: `.checkbox`, `.switch`, `.slider`, `.choice`, `.option`, `.textField`,
  `.dismiss`, `.list`. So do `.scrollBar` and `.focusRing`. All are in `StandardStyle.swift`.
- **Controls use the ordinary values where they can.** A checkbox is a box with a fill and outline, whose
  mark has the text's colour. `.on`, `.selected` and `.focused` are states like the others.
- **What doesn't fit is in a struct of its own,** a `StyleValues`: `$0[SliderStyle.self].track = .black`. Apps add
  theirs in the same way. Its values start from the theme, so nothing has to be registered.
- **`shade` and `opacity` are how hovering, pressing and disabling show.** They work with any colour,
  so a control needs no rules of its own for them, only to draw with `style.shaded` and `style.dimmed`.
- **A control can give states to only one child** (`states(ofChild:)`). So an option in a choice is an
  ordinary tagged box around a text.
- **`ButtonFace`, `BooleanLook` and `ListLook` remain** for drawing by hand, with `state.style` to draw from.

The demos:

- **All four use tags,** each with its sheet in a `StyleSheet.app(_:)`. Hardly any numbers are left in layouts:
  the widths of dialogs, and the columns of grids.
- **A tag can have a parameter,** as a function: `.goal(2)`. And one can build on another through the text's
  colour, which passes down: `.dot` fills with it, so a dot in a `.goal(2)` row has that goal's colour.
- **`.empty.tag(.separator)`** is a plain shape, with its size from the sheet.
- **A tag that the sheet doesn't have is reported once,** in debug builds.
- **Layers are placed where their true edges round to,** however deeply they are nested. Tagged stacks have
  layers, and rounding each from its parent's rounded corner had made some a pixel too large.

Then `color:`, `size:`, `.background`, `.border`, `.rectangle` and `.circle` went, so there is one way to
give something a look. `theme:` stays, for a layout without a sheet of its own; so do `gap:` and `.padding`.

### Laying out only what changed

A layout used to redo everything for any change in what it read, a colour included. With `shrinkingTo:` it
did so about nine times, looking for the size that fits. Now:

- **Results are kept.** Each step of an element's layout runs again only if it is given something else, or if the
  element or something in it changed: its arrangement, its padding or minimum size, or which children are there.
  A new colour changes none of those, so it lays out nothing.
- **Arrangements are `Equatable`,** which is how a change is noticed. They are structs of plain values, so Swift
  writes the comparison.
- **It must give what a layout from scratch gives.** `KeptLayoutTests` makes random changes and compares the two.
- **What each layer reads while drawing is tracked separately,** not inside the frame's own tracking. Swift copies
  all the outer one has at the end of each inner one, which took a fifth of the time when every day was redrawn.
- **A change is drawn once.** What changed during `update` used to ask for another frame, though it was about
  to be drawn anyway.

UI2CalendarDemo at 1100 x 560, where it has to shrink; release build, processor time per frame:

| | Before | Now |
|---|---|---|
| Drawing again, nothing changed | 4 ms | 4 ms |
| A goal's name changes | 16.6 ms | 9.7 ms |
| A day is marked, which redraws all 365: they read one dictionary | 31 ms | 15 ms |

## Step 14: fingers

*2026-12-25*

From trying UIDemo on an iPhone:

- **A finger that moves up or down scrolls.** `TouchScrolling` does this for a whole live UI, by making the
  same `.scroll` events that a wheel does, so `ScrollLayer` and custom layers needn't know. The control
  under the finger is pressed at first; when scrolling starts, its press is cancelled.
- **A control that needs the drag says so,** with `usesDrags`: sliders, text fields, and a list's grips.
- **On a phone, no text field starts with the keyboard,** whatever `.startsFocused()` says, since the on-screen
  keyboard only comes up for a tap. Closing it, or leaving the page, takes the
  keyboard from the field.

## Step 15: small fixes from the first manual tests

*2026-12-25*

- **A slider measures a drag against where it was when pressed,** as its value may move or resize it (a zoom).
- **Being given the keyboard is not the same as the window getting the focus back.** The first calls
  `tookKeyboard()`, where a text field puts its caret at the end. `focusGained` comes for both.
- **Tab scrolls to what it reaches,** by as little as shows it. A click doesn't: it's already in view.
- **A key that a control has no use for goes to the elements around it,** innermost first, with the
  index of the child it came from: `handle(_:fromChild:)`. A list uses this for the Delete key. The
  control in the next row like the one deleted then has the keyboard.
- **Shrinking to fit is exact.** It was to the nearest 0.002, which made the bottom of a UI move in steps
  while its window was resized.

## Step 16: dragging list rows

*2026-12-25*

- **Nothing moves until the row is let go.** A line shows where it would go, and the row is tinted. Before,
  rows changed places under the pointer, which was hard to follow. `ListModel.move` is now called once
  per drag. No line means that letting go changes nothing.
- **Escape cancels, and so does letting go well to the side** (40 points). Above or below doesn't: it is
  easy to go too far while scrolling, even out of the window. Escape works for any control with `usesDrags`: its press is cancelled, as when a finger starts to scroll.
- **Near the edge or beyond it the list scrolls,** faster nearer to it, but only when dragging toward that edge, so a
  row there can be picked up.
- **The row goes to the last place that shows,** when the pointer is beyond the edge.
- **A layer can draw over the elements inside it,** with an `overlay`. The line needs it, as a list's own
  layer is behind its rows. `ListLook.drawDrag` sets how it looks.

## Step 17: editing text on a phone

*2026-12-25*

- **A real text field of the browser lies over each text field,** on phones and tablets. The copy and paste
  menu, the handles, the magnifier and the arrows from field to field come only with those. It takes the
  touches and does the editing, and shows the caret and selection. Its text is transparent: `TextFieldLayer`
  still draws the text, so its look comes from the style sheet as always, and it is cut off where the UI is.
- **It is there before the first tap.** Tried on an iPhone in a page of its own: a field that came with
  the tap didn't behave like a real one at first. One that was always there did.
- **A layer describes its fields** (`Layer.textFields(in:)`, with `RealTextField`), and the browser's are made to
  match after each event and frame. Nothing else in the UI knows about them. Elsewhere
  `LineEditor` does the editing.

## Step 18: larger controls for fingers

*2026-12-25*

An app had to make a sheet for touch and choose it itself, so in the calendar nothing was larger on a phone.

- **A sheet has both:** `sheet.addForTouch(.day) { $0.minSize = ... }` is a change that only applies for touch. It is
  otherwise like any other, in the order added.
- **The device decides,** by whether its main way to point is a finger. `sheet.isForTouch` overrides that.
- **JynxUI2's own controls have touch changes from the start,** most of them to 44 points.
- **A `ButtonFace` needs no size of its own:** its tags give it one, so that the sheet can change it. One that
  does give a size is never smaller than that, but can't be made larger for touch without a tag.

This will do for now, but touch shouldn't be a special case: see "Styles don't say enough for general rules" in
docs/design-issues.md.

## Step 19: moving everything off JynxUI

*2026-12-26*

- **`Size` is beside `Rect` in Jynx2D, and `ModalResult` in JynxCore,** as Jynx itself needs them.
- **A layout can be a layer in another one:** `layout.layer(in: context)`, for SpriteDemo's caption, which sits on a panel of
  sprites in a `GroupLayer`.
- **SpriteDemo and AudioDemo use JynxUI2.** AudioDemo's actions and texts are now in its model. A row of a grid that
  occurs several times is a function that takes key paths, joined with `appending(path:)`.
- **An `AppView` is an ordinary layer,** no longer a node, so it can be used without a layout too. `.app(view)` is a thin
  layer that puts it in a layout. The same view can be in several arrangements of a `firstFitting`, and the app
  goes on when the arrangement changes. If it had the keyboard, it loses it then.
- **An app that wasn't drawn in the last frame isn't shown,** and its needs don't cause frames. Nothing has to pause it.
- **`takesKeyboardWhenClicked`** is what text fields and apps have in common. An app keeps the keyboard when a
  button outside it is clicked.
- **Tab leaves an embedded UI** after its last control, where a UI filling the window starts again at its first.
- **The old JynxUI, its `UILayer` and its tests are gone.** `Theme`, `Binding`, `EdgeInsets`, `Alignment` and `Axis` are now here, and
  `ModalResult` is in Jynx, beside the modal layers.
- **Controls have tests of their own,** for what the old tests checked: values set by the pointer and the keys, and
  selecting, cutting and pasting text. For those, a `LayerContext` finds its app only when asked.
- Not brought over, as nothing uses them: radio buttons, shapes and images as elements, spans in grids, Home and
  End in a choice, and sticking with an arrangement until there is room to spare.

## Open

- On a phone, a finger that starts on a text field doesn't scroll what the field is in.
- Characters that the font doesn't have, such as emoji, are drawn as a box. On a phone the caret is then a
  little off, as the browser's field uses another font for them.
- Working out where layers are in every frame, though they only move with a layout: now the
  largest cost of drawing many (1.1 of 3.6 ms in the calendar).
- Reordering list rows with the keyboard.
- The ring is always a rounded rectangle, whatever shape a `ButtonFace` draws.
- `.tag` after a list goes on a box around it, so a tag for the gap between rows has to be in `.list(row, \.tasks, .rows)`.
- Behaviors that differ by item (one that can't be deleted), and selecting rows.
