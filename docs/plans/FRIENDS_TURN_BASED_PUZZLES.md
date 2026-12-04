# iOS plan: puzzles, friends and turn-based games

Written 2026-11-27. Status: all three releases are built, each on its own branch (`feature/puzzles-1.1`, `feature/friends-1.2`, `feature/turn-based-1.3`), against the web repo at `c961a56`. None is merged, uploaded or deployed.

### Where the build differs from this plan

| Plan | Built | Why |
| --- | --- | --- |
| `PuzzleSession` conforms to `GamePresenting`, so the game screen is reused | Puzzles have their own screen (`PuzzlePlayerView`). The board, tiles, shape overlay and player cards are shared through a session-free `GameBoard`; `GamePresenting` and `GameView` are untouched | The game screen has no button row on phones and knows only local and online sessions. The owner asked for a fixed layout: board in the middle, help on the left of the button row, the way on on the right, nothing scrolling |
| Four goal types | Five: `draw` ("Save the draw") was added on the web on 2026-11-29 | A client without it has no daily on the nine days that use it |
| A hint outlines the answer | A hint marks a 3×3 region that holds the answer, placed from the puzzle id exactly as on the web | Web change; it reads at 4×4 and does not give the cell away |
| Lesson packs bundled in the app target | Bundled as `SquareOffCore` resources, with a manifest naming the web commit | The parity tests, the mock backend and the app all read the same files |
| Packs refreshed when `content_version` changes | The catalogue's ids and revisions are compared with the device's copies; only changed or new puzzles are fetched, one by one, at most 20 per refresh | The catalogue never carries solutions, so there is no pack to download |
| Golden fixtures assumed to exist | Added: the server's recorded games for 4×4 to 12×12, replayed ply for ply in `GoldenEngineTests` | The iOS repo had none |
| Attempt queue in a `LocalGameStore`-style store | One Codable blob per backend in UserDefaults (`PuzzleCenter.Saved`): queue, solved set, streak, cached dailies, fetched puzzles | One writer, one key |
| The web client as the reference for the offline queue | Per-item results, as the contract says: stored and refused items leave the queue; a whole-batch 422 falls back to single sends; a plain 404 or 405 keeps the attempt | The web clears the whole queue on any 2xx and drops everything on a whole-batch 4xx |
| An archive of past dailies | No list. A past daily opens by link (`/puzzles/daily?date=`) and is recorded as `archive` | The web has no archive screen either |
| Daily card always shown | Shown once the catalogue says the server runs a daily | A server without the puzzle routes (production before the web deploy) would only offer an error |
| A daily reminder at a chosen time | A week of single local notifications, re-planned when the app comes forward and after a solve | A repeating notification cannot skip a day that is already solved |
| `-demoScreen puzzle` | Also `learn`, `lessons`, `daily`, and `-demoPuzzleState` for a puzzle in a given state | Screenshots without a way to tap the simulator |
| **1.2** One "inbox store" | `SocialCenter`: the inbox poll plus the friends list, blocks, the add-me code, settings and invitations | One place for everything the Friends tab and the badge read |
| Live challenge: "pick a friend from the waiting room" | The host's waiting room lists friends with an Invite button; the invited player gets a prompt over the app and an Invitations row in Friends. Waving the prompt away declines the invitation | As on the web, where dismissing declines |
| Username editing | Also an optional display name, and "Show when I'm online" in Preferences | Both are in the built contract |
| The add-me link the server returns | The app builds the link from the code and its own site address | The server's URL follows the server's settings (it is a localhost address on the docker stack) |
| The server's `PlayerCard` | Called `PlayerSummary` in Swift | The app already has a `PlayerCard` view |
| Block list and add-me code fetched with the tab | Fetched once per account | Those routes allow 60 calls an hour |
| Turn-based challenges in the inbox | Counted on the badge; no screen for them until 1.3 | 1.3 adds the games list |
| **1.3** `AsyncGameSession` conforms to `GamePresenting` | `TurnBasedGameSession` with its own screen, sharing `GameBoard` and the player cards | Same reason as puzzles: the game screen has no action row on phones, and the owner asked for the live-game layout with the buttons on screen |
| "Moves are confirmed, sent with the current ply" | As planned; in addition any refusal reloads the game, and a tap on the selected tile lets go of it | The server's position is the truth after a refusal |
| "Every few seconds while the opponent is online, slower otherwise" | 5 s and 30 s, and only while the opponent is to move | The web's numbers and rule |
| Push sent for the first move | No "your move" push for the first move of a game; "challenge accepted" covers it | Server change |
| "Game over" push to both players | To the player who did not end the game (both on a timeout) | Server change |
| Permission "at a sensible moment" | On the first challenge sent or accepted, and when a notification switch is turned on | |
| Tap routing through `DeepLink` | Routed by the payload's `type` and ids (`PushRoute`); the payload's URL follows the server's settings | On the docker stack that URL is a localhost address |
| `PrivacyInfo.xcprivacy` reviewed | Device ID (the push token) is declared in the manifest; the matching answer in App Store Connect is an owner step | `docs/app-store/release-1.3.md` |
| Provisioning profile regenerated, signed `make release-check` | Done on 2026-12-02 once the owner turned on Push for the App ID and regenerated the profile. The check written for it was wrong: it expected `production` in the archive, which is always signed for development | `release-check` now checks the archive for push and the entitlements file for `production`; the new `make export-check` checks the exported build |
| Rematch shown on the finished game | Offered once per game from the game screen; the offer is an ordinary challenge on the other side | The contract has no "pending rematch" on the game object |

The web repo owns the API and data for both features and ships each phase first. Its two specs are `docs/todo/PUZZLES.md` (Track A) and `docs/todo/FRIENDS_AND_TURN_BASED.md` (Track B) in the web repo; they are the contract. This document says what iOS builds, in which release, and what each piece waits for.

## Decisions already made

| Topic | Decision |
| --- | --- |
| Order | Puzzles first, then friends, then turn-based games with push. |
| Daily puzzle | Same puzzle for everyone, personal streak, shareable result. Retries allowed, tries counted. Answers checked on device. No leaderboard. |
| Finding friends | Exact username, or an "add me" code and link. No email lookup. |
| Usernames | Every account gets a valid handle; handles are editable with a cooldown. |
| Turn-based timeout | The player who runs out of time forfeits, after a reminder. |
| Alerts | iOS does not ship turn-based games until Apple push works. |

## Release grouping

| Release | Feature | Waits for (web phase) |
| --- | --- | --- |
| 1.1 | Puzzles and the daily puzzle | A0 to start, A1 for the daily, A3 for launch content, A4 for progress sync |
| 1.2 | Friends, presence, live challenges | B0–B3 |
| 1.3 | Turn-based games and push notifications | B4a–B6 |

## 1.1 Puzzles

**What to build**

- **Puzzle model and decoder** in `SquareOffCore`, matching the shared JSON format (snake_case, 0-based `[row, col]`, slots 1 and 2). Skip puzzles with an unknown `schema_version` or goal type.
- **Parity test:** replay every bundled puzzle through the Swift engine and compare with its `expect` block (scores, multipliers, shape counts per step). This is the same guarantee the rulebook demos get from `RulebookDemoTests`.
- **Position setup:** replay `setup` placements through `place(at:by:)`, as `DemoBoardView` does. Do not build a `Game` from a bare board: shapes already on it would score again.
- **`PuzzleSession`** conforming to `GamePresenting` (`Features/Game/GamePresenting.swift`), so `BoardView` and the game chrome are reused. Add protocol-extension defaults for the online-only members first; today only `reconnect()` has one.
- **Puzzle player UI:** prompt, hint, wrong-move feedback (show the opponent's reply, then reset), show solution, retry, solved state.
- **Where it lives:** the Learn tab gains Lessons and Daily next to Rules; a daily card on Home.
- **Content:** lesson packs are bundled in the app (copied from the web repo at a pinned commit by a sync script) and refreshed from the catalogue when `content_version` changes. The daily is fetched and cached; future dailies are never bundled.
- **Progress:** attempts are queued on device and sent in batches, so puzzles work offline. Guest progress follows the account on login, like guest games do.
- **Streak and share:** streak from the server when online, shown from cache otherwise; share text with puzzle number, tries and streak.
- **Daily reminder:** a local notification at a time the player picks. This needs notification permission but not Apple push.
- **Deep link:** `/puzzles/daily` and `/puzzles/<id>` in `App/DeepLink.swift`, `AppModel.open`, and `DeepLinkTests`. The web side adds `/puzzles/*` to the AASA file.
- **Mock backend and screenshots:** puzzle endpoints in `MockSquareOffAPI`, a `-demoScreen puzzle` launch argument, and a store screenshot.

**What exists to build on**

- `Game` / `Board` / `preview`, move-list replay, `SplitMix64`.
- `MoveEvaluator` for one-move feedback. It looks one move ahead only, which is why multi-move puzzles carry scripted replies.
- `RulebookDemo` (`Features/Learn/RulebookDemos.swift`): already a `setup` + `moves` format.
- `LocalGameStore`'s Codable snapshot pattern, for the attempt queue and cached daily.

## 1.2 Friends

**What to build**

- **Username editing** in Profile (new optional `display_name` in the profile payload).
- **Friends tab:** friends with online dots, incoming and outgoing requests, add by username, share my "add me" link, block and report.
- **Inbox store:** one polled endpoint while the app is in the foreground. It drives the tab badge and is also what marks the player online. Stop polling in the background.
- **Live challenge:** pick a friend from the waiting room; accepting hands a room code to the existing `RoomCoordinator` join flow.
- **Deep link:** `/friends/add/<code>` (confirm before sending the request).
- **API surface:** new methods on `SquareOffAPI`, DTOs, mock state, `SpyAPI` coverage and captured fixtures, following the existing parity conventions.

**Tab layout:** Play · Learn · Friends · Profile, as built; turn-based games are listed inside Friends in 1.3.

## 1.3 Turn-based games and push

**What to build**

- **`AsyncGameSession`** conforming to `GamePresenting`, backed by REST instead of the socket. The game arrives as participants plus a turn list in the replay shape, so the board is rebuilt with the same logic `ReplayView` uses. Moves are confirmed, sent with the current ply, and the server's answer replaces local state.
- **A third session slot** in `AppModel` beside `activeGame` and `activeOnlineGame`, and copy for "leave" and game-over that fits a game lasting days.
- **Games list:** Your move, Their move, Finished, with deadline countdowns; challenge sheet (friend, board, pace, who starts); resign and rematch.
- **Polling:** every few seconds while the game screen is open and the opponent is online, slower otherwise.
- **Push notifications:**
  - Push capability on the App ID, `aps-environment` in both entitlements files, and `make release-check` updated to expect it.
  - The "Square Off App Store" provisioning profile must be regenerated after the capability is added (the export signs manually with it).
  - Permission prompt at a sensible moment (first challenge sent or accepted), device-token registration, token removal on logout.
  - Tap routing through `DeepLink` to `/game/<id>` or Friends; badge count from the inbox.
  - Settings toggles per notification category.
- **Deep link:** `/game/<id>`.

## Owner actions

1. Apple push key (`.p8`) for the server, and the Push Notifications capability on the App ID.
2. App Privacy answers and `PrivacyInfo.xcprivacy` reviewed when friends and push tokens arrive; review notes updated to describe block and report (guideline 1.2).
3. Age rating questionnaire re-checked once players can find and challenge each other.

## Testing approach

- Core: decoder and parity tests for every bundled puzzle; session tests for wrong move, scripted reply and solved state.
- Net: DTO decoding against fixtures captured from the docker server after each web phase (`scripts/capture_rest_fixtures.sh`).
- App: `SpyAPI` tests for the attempt queue, inbox polling, challenge accept and the move/conflict path; deep-link tests for each new path.
- Device: one pass on the phone per release, including a push delivered to a backgrounded app and a universal link from Mail.
