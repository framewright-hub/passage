# Reminders and Calendar

Source of truth: `TaskSync` in `Sources/PassageCore/TaskSync.swift` (the rules and the items), `AppleTasks` in
`Sources/PassageApple/AppleTasks.swift` (EventKit, shared by the Mac and the iPad). Off until the student switches it
on in Settings and the system grants full access. Android has no counterpart yet.

## Items

| What | Reminder | Calendar event |
|---|---|---|
| A paper on the reading list with a due date, not done | `Read: <title>` at 9:00 on the due day, an alarm at 9:00 while it is ahead, note: byline and `Open in Passage: passage://open?key=<citekey>`, URL: the same link | no |
| A draft with a `deadline` | `Hand in: <title>` at 9:00, note: `Draft in Passage: <file>` and the word goal | all-day event on the deadline, same title and note |

Reminders go to a list the student chooses; the first time Passage makes a list called Passage.

## Rules

- Passage changes only items it made; it remembers them by id (`read:<citekey>`, `draft:<file>`) in
  `apple-tasks.json` next to the index.
- A reading reminder ticked off in Reminders marks the paper as read; a paper marked read in Passage ticks its reminder
  off. A reminder is deleted when the due date is cleared or the paper leaves the list; a finished one stays.
- An item the student deleted is not made again until its date or title changes.
- iCloud can give a reminder a new identifier: Passage finds it again by its `passage://` link or its draft note.
- Before it makes an item, Passage looks for one it made on another device for the same paper or draft (same link or
  same first note line) and takes that one over. With the Mac and the iPad on one Apple account the items are not made
  twice; when the two reading plans differ, the device that synced last sets the date.
- While Reminders is on, the iPad's own due-day notification is not used, so a due date rings once.
- Remove Everything Passage Added switches both off and deletes the items Passage made, ticked-off reminders too, and
  the Passage list when nothing else is in it.
