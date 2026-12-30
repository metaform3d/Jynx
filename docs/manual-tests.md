# Manual tests

Checks still to be done by hand, because the automated tests can't tell how something feels, or
need a real phone, clipboard or window. Each is one action in one configuration. Delete a line
when it passes. When it fails, say what happened under it. Add a line when a change needs one.

## Target: iPhone/Safari

Upload with `jynx vercel -b <demo>`. Each upload replaces the last.

### UIDemo

- [ ] Type more than fits, then drag a handle to the start: the highlight stays on the right letters
- [ ] Set the zoom to 150%, then select a word in the field: the highlight is on that word
- [ ] Take one of the keyboard's suggestions: the word appears once
- [ ] Look at the checkboxes, switches and buttons: they are large enough to tap, and everything fits

### CalendarDemo

- [ ] Tap a month: its dialog opens with days large enough to tap

### Habit

- [ ] Share > Add to Home Screen: the hexagon with 31 is the icon, and its black border still shows against the background

## Target: Desktop browser

Serve with `jynx host -b <demo>`.

### UIDemo

- [ ] Type an emoji from the system's emoji picker (often Ctrl+. or Super+.): it appears once in the field
	- couldn't figure out how
- [ ] Drag a row well to the side of the list and let go: the line disappears, and the row stays where it was

These need your own IDs in Examples/UIDemo/Services.swift (see "Keeping data in the user's account" in the README):

- [ ] Storage > Google Drive, and sign in with a real account: the dialog says "In Google Drive, and up to date."
- [ ] With the list in Google Drive, move to Google Drive in another browser too, and choose Google Drive's list if asked: both show the same list
- [ ] An hour after signing in to Google, change a task: the button says "Storage (!)", and signing in from there takes no more than choosing the account
- [ ] Storage > iCloud, and sign in with a real account: the dialog says "In iCloud, and up to date."
- [ ] In Safari, Storage > iCloud: Apple's window opens, and isn't blocked as a pop-up

### SpriteDemo

- [ ] In a browser with WebGPU (the console says `drawing with WebGPU`), press Escape: the demo behind the menu is smoothly blurred

### CanvasDemo

- [ ] In Firefox, drag a PNG from the file manager over the page: a blue frame shows, and dropping it changes the picture
- [ ] In Firefox, drag a text file over the page: the pointer says it can't be dropped, and letting go doesn't leave the page

### Habit

- [ ] Look at the browser tab: it shows the hexagon with 31, and it can be made out at that size

## Target: Linux

Start with `jynx run -b <demo>`.

### CanvasDemo

- [ ] Press Space to spin, Space to stop, wait a few seconds with the mouse still, then Space again: it goes on from the same angle
- [ ] Drag a PNG from the file manager over the window and out again: a blue frame shows only while it is over the window
- [ ] Drop a PNG on the window: it replaces the picture
- [ ] Drop a text file on the window: a message says it isn't an image

### Habit

- [ ] After `jynx install -b Habit` on GNOME, start Habit from the app list: the hexagon with 31 is its icon there and in the dock

### BlockChains

- [ ] Press 1 on the numpad with the pointer over a block: the block changes to the first colour

### AppViewDemo

- [ ] Click the cube, then press Tab until the keyboard has gone through the counter's buttons: it goes on to the sidebar
- [ ] Drag the window from wide to narrow: the cube goes on turning, and the counter keeps its count

### UIDemo

- [ ] In the tray menu pick a phone size, then drag the list up with the mouse: it scrolls as with a finger
- [ ] Set Is Touch to Disabled at a phone size, then drag the list with the mouse: it doesn't scroll
