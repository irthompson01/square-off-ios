# Release 1.1: puzzles and the daily puzzle

**Not released on its own:** puzzles ship inside 1.3.0, and the combined store text and checklist are in `release-1.3.md`. This file is kept for the feature's notes.

Nothing here is submitted. 1.1 can only go out after the web repo's puzzle routes are deployed to production: without them the lessons still work (they ship in the app), but there is no daily puzzle and progress is not stored.

## What's New (App Store Connect, en-US)

```
Puzzles are here.

• Lessons: 80 short positions that teach one idea at a time, from your first square to endgames you have to win or save.
• Daily puzzle: one new puzzle a day, the same for everyone. Keep a streak going and share your result.
• Hints and solutions when you are stuck, and the reason a wrong move fails, played out on the board.
• An optional reminder when today's puzzle is waiting.
```

## Review notes to add

- Puzzles need no account. A guest's progress follows the account at sign-in, like guest games do.
- The app asks for notification permission only when the player turns on "Daily puzzle reminder" in Profile › Preferences. The reminder is a local notification; the app does not use push notifications in this version.

## Before submitting

- [ ] Web: puzzle routes deployed to production, and `/puzzles/*` live in the AASA file.
- [ ] `scripts/sync-puzzles.sh <web repo> <deployed commit>` if the lesson packs changed since `c961a56`; then `make test`.
- [ ] `make bump BUILD=<n>` (version is already 1.1.0), `make release-check`, `make testflight`.
- [ ] On the phone, against production: solve a lesson, solve the daily, open `https://square-off.com/puzzles/daily` from Notes or Mail (universal link), turn the reminder on.
- [ ] New screenshot `09-puzzle` from `make screenshots`, if it is wanted in the store listing.
- [ ] App Privacy: no change. Attempts are gameplay content linked to the account, already declared.
