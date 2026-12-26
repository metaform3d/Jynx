# Moving Habit to JynxUI2

*Plan, 2026-12-26. Step 1 is done. Delete this file when all of it is.*

Habit is about 600 lines in four files. UI2CalendarDemo was made as a smaller version of it, so nearly
every part has been tried already. **JynxUI2 needs nothing new.**

## What must not change

- **Saved data.** The keys (the year, and `goals`), the app's title, which the place they are saved comes
  from, and the `Codable` types `CalendarState` and `GoalState`.
- **The look,** apart from the differences listed below.

## What becomes what

| Habit now | With JynxUI2 |
|---|---|
| `static var model`, read from inside controls | The layout's model, given to every face and action |
| `DOYButton`, a `Button` subclass | `DayFace: ButtonFace`, with its size from a `.day` tag |
| `FullMonthButton`, a `Button` subclass | `MonthFace: ButtonFace`, with a `.bar` tag |
| `SizeSelector` | `.firstFitting` |
| `.hidden(when:)`, `.disabled(when:)` | `.show(\.[hasGoal: 1])`, `.enable(\.[isOver: day])` |
| `Label { model.stats(i) }` | `.text(\.[stats: 1])` |
| `MonthLayout`, changed before its dialog opens | A function that describes one month, called when it is shown |
| `UILayer` with `autoScale = 0.8` | `Layout`, with `arrange(filling:shrinkingTo: 0.8)` |
| Colours, sizes and paddings in the layout | One `StyleSheet.app` |

## Steps

Each is a commit that builds and runs.

1. **Done: prepare the model.** Each day is an `@Observable` object, so in the new UI marking one redraws only what shows it. The
   saved format is the same. Today's day number is right in every month. A goal's description is on its own line.
2. **Give the model what the UI will show:** the subscripts and texts in the table. The old UI goes on working.
3. **Move the whole UI:** the page, the three dialogs, the two faces and the style sheet. This is one step, because a
   half-moved UI would need both systems and two themes. About 300 lines go, and fewer come back.
4. **Remove what is left over:** `Habit.model`, `MonthLayout`, `Palette`'s unused colours.
5. **Compare with the old version:** pictures of both at desktop and phone sizes, then a short list of manual tests.

## What will look different

- **The focus ring is a rounded rectangle,** not the day button's own shape.
- **A press or hover** darkens by the style sheet's amounts, which are nearly the same.
- **On a phone, controls are larger,** and text fields are the browser's own while typing.

## To decide

1. **The day buttons on a phone.** They are 35 by 43 points already, so they need no touch size. A month's dialog is
   then 365 points wide with its margins: it fits an iPhone, but not the narrowest Android phones (360) unless the gap
   between days is a little smaller for touch. Recommended: a smaller gap.
2. **Midnight.** Habit works out today only when it starts, so one left open doesn't let you mark the new day, and
   stays in the old year after 31 December. It does this now too. Recommended: leave it until after the move.

## While moving

- **No test target:** Habit is small enough to test by using it. Assertions check what it assumes.
- Habit uses Jynx from the folder beside it, so it needs the `ui-node-redesign` branch checked out there until that
  is merged.

## Afterwards

The old JynxUI is then used only by AppViewDemo, AudioDemo and SpriteDemo. Once those are moved, and `Theme`,
`Binding`, `Size` and the like are taken out of it, it can go.
