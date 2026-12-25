# Manual tests

Checks still to be done by hand, because the automated tests can't tell how something feels, or
need a real phone, clipboard or window. Each is one action in one configuration. Delete a line
when it passes. When it fails, say what happened under it. Add a line when a change needs one.

## iPhone/Safari

Upload with `Scripts/vercel-make <demo>`. Each upload replaces the last.

### UIDemo

- [ ] With the keyboard open, tick a task: the keyboard stays open
- [ ] With the keyboard open and a task typed, tap "Add": the task is added and the keyboard stays open
- [ ] With the keyboard open, switch to another app and back, then tap the field once: the keyboard opens
- [ ] Type more than fits, then drag a handle to the start: the highlight stays on the right letters
- [ ] Set the zoom to 150%, then select a word in the field: the highlight is on that word
- [ ] Hold the E key and choose é: it appears once in the field
- [ ] Take one of the keyboard's suggestions: the word appears once
- [ ] Flick the list, then touch it while it moves: it stops, and nothing is ticked
- [ ] Scroll the list with a finger that starts on a checkbox: the task isn't ticked
- [ ] Scroll the list with a finger that starts on an X: the task isn't deleted
- [ ] Drag a row by its grip and let go: a line shows where it will go, and it goes there
- [ ] With more tasks than fit, drag a row to the bottom edge and hold: the list scrolls at a good speed
- [ ] Drag the zoom slider: it follows the finger
- [ ] Look closely at small text: it is sharp
- [ ] Reload the page: the tasks are kept

### UI2CalendarDemo

- [ ] Open the page: months show bars, and everything fits the screen
- [ ] Tap a month: its dialog opens with days large enough to tap
- [ ] Tap a day in the dialog: only that day is marked
- [ ] In "Goals", with the keyboard open, tap its up and down arrows: the page scrolls no more than it needs to

## Desktop browser

Serve with `Scripts/run-web.sh <demo>`.

### UIDemo

- [ ] Type an emoji from the system's emoji picker (often Ctrl+. or Super+.): it appears once in the field
- [ ] Drag the zoom slider slowly from one end to the other: the zoom never jumps back
- [ ] Drag the browser window's edge: the page doesn't flicker
- [ ] Put the caret in the middle of some text, press Alt+Tab twice: the caret is where it was
- [ ] With more tasks than fit, press Tab until past the last one shown: the list scrolls to each
- [ ] Press Tab to reach a task's checkbox, then Delete: the task goes, and the next has the ring

## Linux window

Run with `Scripts/run-native.sh <demo>`. UIDemo uses your real saved list, unless you put
`JYNX_STATE_DIR=/tmp/jynx-test` before the command.

### UIDemo

- [ ] Copy text in another app and press Ctrl+V in the field: it is pasted
- [ ] Select text in the field, press Ctrl+C, and paste it in another app: it is the same text
- [ ] Click in the field, switch to another window and back: the caret hides, then returns
- [ ] Tick a task, quit and start again: it is still ticked

### UI2CalendarDemo

- [ ] Drag the window's edge: the layout follows smoothly
