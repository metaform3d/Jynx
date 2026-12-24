# Manual tests

Things to check by hand in the JynxUI2 demos, because the automated tests don't cover how they
feel, or need a real window, clipboard or browser. Notes in *italics* are behaviour expected
from the code that may not be what we want.

Last full pass: not yet done.

## UIDemo

It uses your real saved to-do list. To use a scratch one instead:

    JYNX_STATE_DIR=/tmp/jynx-test Scripts/run-native.sh UIDemo

### Text field

- [ ] The first click selects everything, the next places the caret, and a double-click selects all
- [ ] Dragging selects, including past either end of a long line
- [ ] Shift with arrows, Home, End or a click extends the selection
- [ ] Cut, copy and paste work with another app, and pasted lines are joined with spaces
- [ ] Accents, emoji and input methods type correctly
- [ ] Switching windows hides the caret and brings it back
      (*clicking back into the field will probably select everything*)

### List

- [ ] Dragging by the grip feels right, including past the tall wrapped task and quickly to either end
- [ ] Pressing an X, sliding off and releasing doesn't delete
- [ ] "Hide finished" removes the grips, and ticking a task then makes it disappear
- [ ] With a long list, the wheel or touchpad scrolls the right way at a good speed, and rows are
      cut off cleanly
- [ ] Dragging works while scrolled (*it won't scroll by itself at the edges*)

### Everything else

- [ ] Tab reaches every control, the arrows move the zoom slider, and Space ticks a task
- [ ] Clicking "Add" leaves the caret in the field
- [ ] Resizing the window very narrow and very short stays usable
- [ ] The zoom slider is comfortable to drag, though it moves as the UI scales
- [ ] Dark and light mode are readable, including disabled buttons
- [ ] "Clear finished": both Cancel and Delete work
- [ ] After quitting and restarting, ticks, order, zoom and theme are all kept
- [ ] Text and lines are sharp on a high-density screen

## UI2Demo

    Scripts/run-native.sh UI2Demo

- [ ] The lamp enables the choice
- [ ] "Large" shows the note, and everything below moves down
- [ ] "Next counter" swaps the counters, and each keeps its own count
- [ ] "Reset" turns the lamp off and disables itself

## UI2ListDemo

    Scripts/run-native.sh UI2ListDemo

- [ ] "Add" adds a row, and "Clear done" removes the ticked ones
- [ ] A ticked row stays ticked when dragged
- [ ] Turning off "Edit" removes the grips and delete marks

## UI2CalendarDemo

    Scripts/run-native.sh UI2CalendarDemo release

(A debug build is slow when the window is wide.)

### Layout

- [ ] Narrowing the window swaps the days for bars, and the header for two rows, at sensible widths
- [ ] Making it shorter shrinks everything a little before anything is cut off
- [ ] Days, bars and buttons show the pointer over them, and presses

### Dialogs

- [ ] A month's name or bar opens that month, with the first day in the right column
- [ ] Marking days in the dialog also changes them behind it, and in the totals
- [ ] "Goals": lowering the number disables rows, and an empty name disables the check mark
- [ ] The X and Escape leave the goals as they were; opening it again shows them unedited
- [ ] "Clear" only clears after the check mark

### Keyboard

- [ ] Tab and Shift-Tab go through everything in a natural order, skipping disabled days
- [ ] The ring is easy to see, and goes away after a click
- [ ] Space and Enter press buttons, and the arrows change "How many"
- [ ] In "Goals" the first name has the keyboard at once, and Tab goes to the next
- [ ] After closing a dialog, the ring is back where it was

## Browser

    Scripts/run-web.sh UIDemo

- [ ] The text field and list checks above, including copy and paste
- [ ] Reloading the page keeps the list
- [ ] On a phone, the on-screen keyboard appears for the field
      (*it may appear at startup, since the field starts focused*)
- [ ] In UI2CalendarDemo, Tab stays in the page and moves between controls
- [ ] On a phone, the list scrolls (*dragging a finger probably won't scroll: only wheel events are handled*)
