# JynxUI's design

How the library works, and why. How to use it is in the README.

**Goals**

1. You can tell what updates, and when, by reading the code that builds the UI.
2. One way for things to change, not several.
3. Fewer features is fine.

**Principles**

1. **Layout and the live UI are separate.** The live UI is a tree of layers (Jynx's `Layer`). Layout is a process that
   says where they go.
2. **Controls work alone.** Each is wired to values in a model and reacts to changes in them itself. It doesn't tell a
   parent, and never causes a layout.
3. **A new layout happens for stated reasons only:** the space changed, or a model value that the description uses for
   something's size did.
4. **Protocols, not class inheritance.** Small units, each with a type, that are composed.

## Where things are

The top folder has the protocols, and the general code that works with anything conforming to them:

| Files | |
|---|---|
| `UIElement`, `LayerContext` | Describing a UI |
| `Arrangement`, `Extent` | Layout: the protocol, and lengths in one dimension |
| `Theme`, `Style`, `StyleValues`, `StyleSheet` | How things look, by tags |
| `StandardStyle` | The tags JynxUI uses itself, and their usual look |
| `PlaceableLayer`, `Looks`, `ListModel` | The other protocols to conform to |
| `Layout`, `Junction` | The live tree and the layout process |
| `HostLayer`, `LayoutLayer`, `Modal`, `KeyboardFocus`, `TouchScrolling` | Connecting it to the app's layers and input |
| `ControlState`, `ClickTracker` | Help for writing controls |

The subfolders have what conforms to them, each with its `UIElement` functions:

| Folder | |
|---|---|
| `Arrangements` | Stacks, grids, padding, spacers, sizes and alignment |
| `Graphics` | Text, dividers, and the boxes behind tagged elements |
| `Controls` | Buttons, toggles, choices, sliders and text fields, with their looks |
| `Containers` | Lists, scrolling and embedded apps |

The general code uses two of these itself: `Border`, as the plain wrapper around an element, and
scrolling, whose position `Junction` keeps.

## Describing a UI

    Layout(model, .vStack([ .text(\.status), .toggle(\.isOn), .choice([...], selection: \.size).enable(\.canChooseSize) ]))

- **A plain value never changes; everything dynamic is a key path into the model.** Display logic is computed
  properties in an extension of the model, where it can be tested without a UI. A key path can have a subscript:
  `.show(\.[hasGoal: 2])`.
- **Actions are the one place for a closure.** It gets the model: `.button("Reset") { $0.reset() }`.
- **The key path is what triggers a layout.** One given to something that sizes an element (`.text(\.title)`,
  `UIElement(sizedBy:)`) causes a layout when its value changes. One given to a control (`.toggle(\.isOn)`,
  `.enable(\.canFinish)`) only redraws it.
- **Modifiers are elements.** `.padding(4)` puts a `Border` around the element, so order matters: `.padding(8).show(\.x)`
  hides the padding too, and `.show(\.x).padding(8)` leaves it around nothing.
- **One element type, children as array arguments.** Leading-dot syntax gives completion. It rules out a result
  builder: Swift joins a line starting with "." to the line before.

### Layouts in layouts

- **Inside another layout, a layout is a description.** Each place it is used gets its own elements and layers. The
  copies share the model, and nothing else: not a press in progress, the keyboard or a scroll position.
- **A layout for a type of model is a `UIElement<Person>`,** placed with `.layout(person, \.leader)`. When the property's
  object changes, the controls stay and show the new one. If the property is nil, the layout isn't there.
- **A press doesn't carry over** to another object. It is cancelled: the layer sees `pointerExit` and no release.
- **Key paths start from the model of the layout they are written in.** Modifiers on `.layout(counter)` use the outer model.
- **The live tree has no model type.** Each `Junction` is tied to its own model when it is made, so one tree, one
  layout pass and one set of triggers cover all the models.

### Hidden and disabled

- **`.show(\.flag)` takes an element out of the layout:** no space, no gap, no input. Its layers and their state are
  kept. What is in it isn't read from the model then, so its key paths may point at things that don't exist.
- **Disabled input is blocked by the layout, not by controls.** Each element's layer sits in a `HostLayer`, which stops new
  presses, scrolling, keys and text. A press that began while enabled can finish, so controls never see half of one.

## Layout

- **Widths first, then heights.** All widths are settled before any height is asked for, so wrapped text can say how
  tall it is. An `Arrangement`'s four methods are those steps, in order.
- **An extent is a minimum, a preferred length and a stretch.** Below preferred, siblings all shrink the same fraction
  of the way to their minimums. Above it, the highest stretch rank takes the slack, by count.
- **Layers are made once** and kept by the tree. A layout only moves them, so they keep their state.
- **A control is told where its parts went** (`placed(size:children:)`), to draw to match. See Controls/Choice.swift.
- **`.firstFitting` goes by width,** the width a version prefers. Widths are settled before heights, so a version can't be
  chosen by its height. Text prefers one line, so a version with a long paragraph is rarely chosen.
- **Shrinking comes last.** The arrangement for the full size is tried first, with narrower versions and wrapped text.
  The size found is the largest that fits exactly, so nothing moves in steps while a window is resized.
- **Layers are placed where their true edges round to,** however deeply they are nested.

### Laying out only what changed

- **Results are kept.** Each step of an element's layout runs again only if it is given something else, or if the
  element or something in it changed: its arrangement, its padding or minimum size, or which children are there.
  A new colour changes none of those, so it lays out nothing.
- **Arrangements are `Equatable`,** which is how a change is noticed. They are structs of plain values, so Swift
  writes the comparison.
- **It must give what a layout from scratch gives.** `KeptLayoutTests` makes random changes and compares the two.

## Style

Layouts name what things are, `.vStack(.dialog, [...])`, and a `StyleSheet` says how that looks.

- **A tag's change is a function on a `Style`,** so it touches only what it mentions, and can adjust a value that is
  there: `.hovered` darkens any fill, whichever tag set it.
- **Tags apply in order, and the last to set a value wins:** first the control's own kind, then those written in the
  layout from left to right, then its states. The order in the sheet doesn't matter, except between changes to the same tag.
- **Only `text` passes down** to the elements inside.
- **States can't change sizes.** The sheet ignores it if they do, so hovering never moves anything.
- **No rules that depend on context** ("buttons in a dialog"): tag the button.
- **On a stack or grid, tags are its own,** so they set its gap. Around anything else there is a box, as with `padding`.
- **What the layout says goes before the sheet:** `gap:` and `.padding` are for exceptions.
- **Every sheet starts with the usual look of the standard tags,** made from its theme. Adding to a tag changes it.
- **A layer says which states it is in** (`PlaceableLayer.states`), and they are applied when drawing. What is inside it has
  them too, so a button's title can change colour with it. A control can also give states to one child, as a choice
  does to the selected option.
- **`.pressed` takes the place of `.hovered`,** so each describes a whole look. `.disabled` comes after both.
- **`shade` and `opacity` are how hovering, pressing and disabling show.** They work with any colour, so a control needs
  no rules of its own for them, only to draw with `style.shaded` and `style.dimmed`.
- **What only one kind of control uses is in a struct of its own,** a `StyleValues`: `$0[SliderStyle.self].track = .black`.
  Its values start from the theme, so nothing has to be registered.
- **A tag can have a parameter,** as a function: `.goal(2)`. One can build on another through the text's colour, which
  passes down: `.dot` fills with it, so a dot in a `.goal(2)` row has that goal's colour.
- **A tag that the sheet doesn't have is reported once,** in debug builds.

**For touch,** `sheet.addForTouch(.day) { ... }` is a change that only applies on devices used mainly with a finger. The standard
tags have such changes, most of them to 44 points. Touch shouldn't be a special case like this: see "Styles don't say enough
for general rules" in docs/design-issues.md.

## Drawing

Controls are `CachedDrawing`: what they drew is kept until something `@Observable` that they read changes. So a `ButtonFace`
or another look mustn't depend on other state that changes; `JYNX_CHECK_CACHED=1` finds it if one does. What each layer
reads is tracked separately, so a change redraws only the layers that read it.

CalendarDemo has about 400 layers. At 1100 x 560, where it has to shrink, in a release build, processor time per frame:

| | |
|---|---|
| Drawing again, nothing changed | 4 ms |
| A goal's name changes | 9.7 ms |
| A day is marked, which redraws all 365: they read one dictionary | 15 ms |

## The keyboard

- **It belongs to the UI, not to layers.** `KeyboardFocus` knows which control has it; the app sees the whole UI as one
  layer. A control says `acceptsFocus`, and gets keys only while it has the keyboard. The ring around it is drawn for it.
- **A click gives it only to text fields and apps** (`takesKeyboardWhenClicked`), and clicking a button doesn't take it from
  them, so typing can go on. Tab reaches the rest, and scrolls to what it reaches.
- **Nothing has the keyboard at first unless the layout says so,** with `.startsFocused()`.
- **Being given the keyboard is not the same as the window getting the focus back.** The first calls `tookKeyboard()`,
  where a text field puts its caret at the end. `focusGained` comes for both.
- **A key that a control has no use for goes to the elements around it,** innermost first, with the index of the child
  it came from: `handle(_:fromChild:)`. A list uses this for the Delete key. The control in the next row like the one
  deleted then has the keyboard.
- **Escape cancels a drag,** or else leaves an embedded app, or else dismisses the modal.

## Touch

- **A finger that moves up or down scrolls.** `TouchScrolling` does this for a whole live UI, by making the same `.scroll`
  events that a wheel does. The control under the finger is pressed at first; when scrolling starts, its press is cancelled.
- **A control that needs the drag says so,** with `usesDrags`: sliders, text fields, and a list's grips.
- **On a phone, no text field starts with the keyboard,** since the on-screen keyboard only comes up for a tap. Closing it,
  or leaving the page, takes the keyboard from the field.
- **A real text field of the browser lies over each text field,** on phones and tablets. The copy and paste menu, the handles,
  the magnifier and the arrows from field to field come only with those. It takes the touches and does the editing, and shows
  the caret and selection. Its text is transparent: `TextFieldLayer` still draws the text, so its look comes from the style sheet.
- **It is there before the first tap.** On an iPhone, a field that came with the tap didn't behave like a real one at first.
- **A layer describes its fields** (`Layer.textFields(in:)`), and the browser's are made to match after each event and frame.
  Elsewhere `LineEditor` does the editing.

## Sliders

A drag is measured against where the slider was when pressed, as its value may move or resize it (a zoom).

## Lists

- **The list is a model object with a protocol,** `ListModel`: its `items`, which `behaviors` the UI should offer (`.delete`,
  `.move`), and a method for each. The UI asks, and the list makes the change, or doesn't.
- **Items are model objects too.** They are recognised by identity, so there are no ids to supply. A row belongs to one
  item and moves with it.
- **Rows don't know they are in a list.** The grips and delete marks belong to a layer behind the rows, which is told where
  the rows landed. `ListLook` draws them.
- **Nothing moves until a dragged row is let go.** A line shows where it would go; no line means that nothing will change. So
  `ListModel.move` is called once per drag. The line is drawn over the rows, by an `overlay`.
- **Escape cancels a drag, and so does letting go well to the side** (40 points). Above or below doesn't: it is easy to go too
  far while scrolling, even out of the window. The row then goes to the last place that shows.
- **Near the edge or beyond it the list scrolls,** faster nearer to it, but only when dragging toward that edge, so a row
  there can be picked up.

## Modals

- **A modal is a `Layout` like any other,** centred by its own elements. Its buttons only say how it was closed. What that
  means is up to whoever showed it, so a form edits a draft model, copied back on `.ok`.

## Apps in a layout

- **`.app(view)` places an `AppView`,** which is an ordinary layer. The same view can be in several versions of a
  `.firstFitting`, and the app goes on when the version changes. If it had the keyboard, it loses it then.
- **Tab leaves an embedded UI** after its last control, where a UI filling the window starts again at its first.

## Testing

Most of it needs no window. Layouts are tested from their `Junction`s, and controls by giving their layers events
(`ControlTests`): a `LayerContext` finds its app only when asked.

## Open

- On a phone, a finger that starts on a text field doesn't scroll what the field is in.
- Characters that the font doesn't have, such as emoji, are drawn as a box. On a phone the caret is then a
  little off, as the browser's field uses another font for them.
- Working out where layers are in every frame, though they only move with a layout: the
  largest cost of drawing many (1.1 of 3.6 ms in the calendar).
- Reordering list rows with the keyboard.
- The ring is always a rounded rectangle, whatever shape a `ButtonFace` draws.
- `.tag` after a list goes on a box around it, so a tag for the gap between rows has to be in `.list(row, \.tasks, .rows)`.
- Behaviors that differ by item (one that can't be deleted), and selecting rows.
- `.dismiss` buttons, and Escape in a modal, have no automated tests, as they need an app with a GPU.
