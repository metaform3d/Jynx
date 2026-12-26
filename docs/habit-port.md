# Moving Habit to JynxUI2

*Plan, 2026-12-26. All but the manual tests is done. Delete this file when they are.*

Habit is about 600 lines in four files. UI2CalendarDemo was made as a smaller version of it, so nearly
every part has been tried already. JynxUI2 needed only a
small fix: the title of a button wider than its title was on the left, not in the middle.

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
2. **Done: move the whole UI.** The model is in `Model.swift`, colours and styles in `Style.swift`, and each
   hand-drawn button in a file of its own. `Habit.model` and `MonthLayout` are gone.
3. **Done: compare with the old version,** in Chrome at 1300 x 760 and as a phone, 390 x 664.
4. **To do: try it by hand:**
   - [x] iPhone: tap a month, then its days: they are easy to hit
        - day buttons could be a bit bigger
   - [x] iPhone: in Config, go through all six fields with the keyboard's arrows: each one can be seen
   - [x] Linux: drag the window from wide to narrow: the days change to bars, and nothing jumps
   - [x] Linux: quit and start again: the marks and goals are kept

## What will look different

- **The focus ring is a rounded rectangle,** not the day button's own shape.
- **A press or hover** darkens by the style sheet's amounts, which are nearly the same.
- **On a phone, controls are larger,** and text fields are the browser's own while typing.

## Later: midnight

*On hold.* Habit works out today only when it starts. Left open, it doesn't let you mark the new day, and stays in the old
year after 31 December. The plan:

- **Compare dates, with no timer for midnight,** which sleep or a changed clock would upset: in `update`, and once a
  minute while nothing happens. Only a different day causes a redraw.
- **A new day** changes the model's `doyToday` and the statistics. Nothing else.
- **A new year** loads that year's marks, keeps the goals, and makes the page again, once no dialog is open. `Layout` needs
  a way to be taken off the screen.
- **To decide:** arrows beside the year, to finish December in January and to look back. Without them, the old year can't
  be reached any more, as now.

## Notes

- **No test target:** Habit is small enough to test by using it. Assertions check what it assumes.
- Habit uses Jynx from the folder beside it, so it needs the `ui-node-redesign` branch checked out there until that
  is merged.

## Afterwards

The old JynxUI is then used only by AppViewDemo, AudioDemo and SpriteDemo. Once those are moved, and `Theme`,
`Binding`, `Size` and the like are taken out of it, it can go.
