# Habit at midnight

*On hold.* Habit works out today only when it starts. Left open, it doesn't let you mark the new day, and stays in the old
year after 31 December. The plan:

- **Compare dates, with no timer for midnight,** which sleep or a changed clock would upset: in `update`, and once a
  minute while nothing happens. Only a different day causes a redraw.
- **A new day** changes the model's `doyToday` and the statistics. Nothing else.
- **A new year** loads that year's marks, keeps the goals, and makes the page again, once no dialog is open. `Layout` needs
  a way to be taken off the screen.
- **To decide:** arrows beside the year, to finish December in January and to look back. Without them, the old year can't
  be reached any more, as now.
