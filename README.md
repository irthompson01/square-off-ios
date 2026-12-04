# square-off-ios

iOS / iPadOS app for Square Off. SwiftUI, iOS 18+, dark-only.

Status: **design-refresh pass** on top of the server integration. The app follows the web client's design system (`square-off-react/square-off-app/docs/FRONTEND_DESIGN_SYSTEM.md`): the same tokens, Grapple + Chakra Petch Bold, the claim flip and corner spins on the web's white tiles, two-stroke shape draw-on, the GameScreen chrome, merged Play page, accordion rulebook, auth card, profile and stats. Every flow works against two backends, picked under Profile › Developer (debug builds) or with `-backend mock|live`:

- **Mock (default):** an in-app simulated server. Stateful REST mock (accounts, guests, games, turns, stats, replays; `demo` / `password`), an in-process room server with bot opponents for online play, and simulated engine tiers (levels 7–8). Nothing to run.
- **Live:** the docker stack from `square-off-react` (`main`), or production at square-off.com. Real sign-in (password, Sign in with Apple, Google/GitHub), games recorded to Postgres, levels 7–8 (Grandmaster, Impossible) from the server's engine, real rooms against the web client.

Every game, CPU, matchmaking and socket call needs a session (server release 2026-11-05): the app mints a 30-day guest session on first launch (`POST /create_guest`, token in the Keychain next to the user's, renewed when it gets old, replaced silently after a 401 `session_required`) and sends the user's token instead once signed in. Password sign-up creates a pending account: the emailed link (`/verify-email`, a universal link) opens the app's verification sheet, then the user logs in. On production the sign-up form carries a Cloudflare Turnstile token rendered by `square-off.com/turnstile` in a small web view (`TurnstileView`); the mock and the docker stack need none.

Local games (vs Computer, Pass & Play) always play with the on-device rules and heuristics (levels 1–6 in `SquareOffCore/CPU`); the backend only records them and answers levels 7–8 (6×6 to 12×12), which fall back to Level 6 on device when it cannot be reached. An unfinished local game is saved on device and offered on Home and Play as "Continue game" (the header arrow keeps it; Leave / Home / New game discard it).

## Run it

`make phone` builds, installs and launches on the connected iPhone (`make devices` lists UDIDs; override with `DEVICE=` / `TEAM=`). `make build` / `make test` use the simulator.

1. Open `SquareOff.xcodeproj` in Xcode.
2. Pick the **SquareOff** scheme and any iPhone or iPad simulator, then Run (⌘R).

Debug shortcuts (Product › Scheme › Edit Scheme… › Run › Arguments):

| Argument | Effect |
|---|---|
| `-demoGame cpu\|server\|local4\|busy\|scoring\|over` | jump into a game (Level 3, Level 8 on the live server, 4-player, a busy 12×12, a seeded 8×8 with scores, a finished one) |
| `-demoScreen setup\|rules\|signin\|register\|checkEmail\|verify\|resend\|profile\|stats\|color\|forgot\|feedback` | open a screen or sheet (`-rulesSection <id>` with rules) |
| `-demoScreen learn\|lessons\|puzzle\|daily` | the Learn tab, a lesson track (`-demoTrack <id>`), a lesson puzzle (`-demoPuzzle <id>`) or today's puzzle |
| `-demoPuzzleState hint\|wrong\|refuted\|solution\|solved\|play` | with `-demoScreen puzzle`: the puzzle in that state at once; nothing is recorded. `play` (also with `daily`) plays the solution with the real pauses and records the attempt |
| `-demoScreen friends\|addFriend` | the Friends tab, or the sheet an add-me link opens (`-demoFriendCode <code>`); pair with `-demoSignedIn YES` |
| `-demoScreen turnGame` | a turn-based game full screen (`-demoTurnGame <id>`; on the mock, 4002 is the demo account's game to move in) |
| `-demoInvite YES` | mock backend: a friend invites the demo account into a bot room, so the live-invitation prompt shows |
| `-demoLogin <username> -demoPassword <password>` | sign in at launch on the chosen backend (for checks against the docker stack) |
| `-demoSignedIn YES` | restore the mock `demo` account at launch (pair with `-demoScreen profile\|stats`) |
| `-demoResetToken mock-reset-token-0123456789` | the reset-password sheet, as a universal link would open it |
| `-demoVerifyToken mock-verify-token-0123456789` | the email-verification sheet (any other token shows the failure + resend state) |
| `-demoOnline host\|guest\|spectator\|quickmatch` | online flows against the mock room server with quick bots |
| `-backend production\|local\|mock` | backend for this launch (Release builds only know `production`) |

## Admin console (separate app)

`SquareOffAdmin` is a second target that reuses the player app's code plus `SquareOffAdmin/`: the web console's seven sections (Overview, Live, Users, Games, CPUs, Audit log, Feedback) and search, over `/api/admin/*` (`Packages/SquareOffKit/Sources/SquareOffNet/Admin/`). It has its own bundle id (`com.novastrada.squareoff.admin`), icon and scheme, no URL scheme (Sign in with Apple works: the server accepts the admin bundle id as a native audience), and is never submitted to the store: it only ever carries the `ADMIN_CONSOLE` compile condition. Signing in with an account whose role isn't `superadmin` shows a gate instead of the console; any 403 drops back to it.

```bash
make build-admin | make test-admin | make phone-admin        # simulator build, its tests, install on the iPhone
xcrun simctl launch booted com.novastrada.squareoff.admin -backend mock -demoSignedIn YES [-adminSection live|users|games|cpus] [-adminUser <id>] [-adminReplay <game id>] [-adminUsersSuspects YES]
xcrun simctl launch booted com.novastrada.squareoff.admin -backend mock -demoSignedIn YES -demoRole standard   # the gate
```
The user directory hides suspected bots unless its Bots filter says otherwise. The mock console (`MockAdminAPI`) carries 42 users (every 11th a suspected sign-up bot, every 5th password account unverified), 120 games, the eight setup levels plus the retired CNN, feedback and an audit log; writes mutate it and append audit rows, and bulk deactivation (the Users tab's Select mode or "Deactivate all suspected bots" under the Bots filter) skips you, superadmins and inactive accounts like the server. The Overview's health strip has five tiles (Database, Neural model, Engine, Mail, App); the Engine tile reads "Unknown" against a server without the probe. Against production, promote your account through `SUPERADMIN_EMAILS` on the server first. On a phone (`make phone-admin`) the console talks to production unless the gate's server picker (debug builds) says otherwise.

## Fonts, music, sounds

`SquareOff/Resources/Fonts/` bundles Grapple (`GrappleBRK`, the wordmark and short titles, copied from the web client) and Chakra Petch Bold (`ChakraPetch-Bold`, SIL Open Font License, `OFL-ChakraPetch.txt`; headings, buttons and every number). `Resources/Sounds/` holds `button.mp3`, `spin.mp3` and the looping `harmonies.mp3` ("Music by Missy Cundiff", off by default, toggled under Profile › Preferences or the in-game menu). `Theme.display(_:)` / `Theme.game(_:)` are the only places the font names appear.

## Backends

`production` is square-off.com and the only backend a Release build knows. Debug builds default to the in-app **mock** on the simulator and to **production** on a device, and can switch to **Local docker** / **Production** / **Mock** under Profile › Developer (the admin console: the picker under its sign-in card) or with `-backend`. Shared invite links point at square-off.com except on local docker. When the server ends a session (`session_revoked`, `account_disabled`, an expired token) the app drops the token, falls back to the device guest and shows a toast; the mock's Developer panel has "Simulate revoked session".

Signing in brings the device's guest history along: `/login` and `/apple/native` claim the games when the request carries the guest Bearer (the 2026-11-15 server answers `claimed_games`), and after a browser-based provider sign-in the app calls `POST /account/claim-guest` with the stored guest token. On success the guest is forgotten (the server retired it); a server without the route (404) or any other failure leaves the guest in place and the sign-in succeeds. The mock implements the same rules.

## Local server

```bash
cd ../square-off-react/square-off-app && docker compose up -d --build db backend   # branch feature/ios-integration
cd - && scripts/trust-mkcert-simulator.sh          # once per simulator (booted), trusts the mkcert CA
```
Then Profile › Developer › **Local docker**, or launch with `-backend live`. Sign in with any account registered on the local server, or create one from the sign-in screen. Replays, stats and recent games need a signed-in account; guest games are still recorded.

The server side the app depends on is in `main` since the admin-console release (`Authorization: Bearer`, `POST /api/apple/native`, `?client=ios` on Google/GitHub login, WebSocket turn-ownership fixes) plus the `feature/ios-release` branch (`POST /api/account/delete`, `POST /api/password/forgot|reset`, the universal-links `apple-app-site-association` served by Caddy, `JWT_MOBILE_TOKEN_EXPIRE_MINUTES`). Run that branch in docker to exercise deletion, password reset and feedback end to end.

## Release

```bash
make bump BUILD=2            # or VERSION=1.0.1; edits project.yml and regenerates the project
make release-check           # Release archive + plist versions, entitlements, icon alpha, privacy manifest
make export-check            # export with the App Store profile, check production push; uploads nothing
make testflight ASC_KEY_ID=<key id> ASC_ISSUER_ID=<issuer id>   # archive, export (ExportOptions.plist), upload
```
`make archive` / `make export` are the individual steps (`build-archive/`). The upload needs an App Store Connect API key (Users and Access › Integrations › App Store Connect API, role App Manager) saved as `keys/AuthKey_<key id>.p8` (gitignored). `make screenshots` captures the 6.3" iPhone and 13" iPad sets into `build-screenshots/`. The listing text, review notes, App Privacy and age-rating answers, content-rights checklist and the submission checklist are in `docs/app-store/`.

What the store build carries, for App Review:
- Sign in with Apple next to Google and GitHub (guideline 4.8); guest play needs no account.
- Account deletion in two taps: Profile › Account › Delete account (5.1.1(v)); Apple-linked accounts re-authorise so the server can revoke the Apple session.
- `PrivacyInfo.xcprivacy`: no tracking, UserDefaults (CA92.1); data collected: email, name, user id (also a guest id), gameplay content, feedback — all linked to the user, none for tracking. The App Privacy answers in App Store Connect mirror that list.
- `ITSAppUsesNonExemptEncryption = false`, category Board games, universal links for `/guest/*`, `/reset-password` and `/verify-email` on square-off.com and www.square-off.com (associated domains + the AASA served by the site). Password sign-up stays native; only the Turnstile widget is a web view, served by our own site.
- Review notes to include: a production demo account, "Levels 7–8 use our server; levels 1–6 run on device", and that invite links open the app from a second device.
- Still to confirm before submitting: the licences for the Grapple font and the bundled music/SFX.

## Tests

- **In Xcode:** ⌘U runs everything: app tests, plus the rules and networking package tests.
- **Package tests only (fast, no simulator):**
  ```bash
  cd Packages/SquareOffKit && swift test
  ```
- **Live contract tests** against the docker server (guest sessions, the seat rule, CPU moves, two real sockets):
  ```bash
  cd Packages/SquareOffKit && SQUAREOFF_LIVE_API=1 swift test --filter Live
  ```
- **Puzzle routes on the docker server**, through the real client with a fresh guest: `SQUAREOFF_LIVE_API=1 swift test --filter LivePuzzle`.
- **Every web puzzle pack, the daily pool included, through the Swift engine** (the pool is never copied here, so the test reads it in the web repo):
  ```bash
  cd Packages/SquareOffKit && SQUAREOFF_PUZZLE_PACKS=<web repo>/square-off-app/server/src/puzzles/packs swift test --filter ExternalPacks
  ```
- **Server tests** (inside the backend image, no DB): `make test-server` in `square-off-react/square-off-app`.
- Fixtures: REST responses in `Tests/SquareOffNetTests/Fixtures/` captured with `scripts/capture_rest_fixtures.sh`, socket messages in `Fixtures/ws/` captured with `scripts/capture_ws_fixtures.py` (see its header for the docker command). Both need the docker stack on the current server image.

## Puzzles

Lesson puzzles ship inside the app; the daily puzzle comes from the server. The format is the web repo's `docs/PUZZLES.md`.

- **Content:** `Packages/SquareOffKit/Sources/SquareOffCore/Resources/Puzzles/` holds the three lesson packs and a `manifest.json` naming the web commit they came from. Refresh them with:
  ```bash
  scripts/sync-puzzles.sh <web repo> <commit>
  ```
  The script copies lesson packs only. The daily pool and the daily schedule are never bundled: that would ship every future answer, and this repo is public. It also copies the engine golden fixtures (`Tests/SquareOffCoreTests/Fixtures/engine_golden/`, 4×4 to 12×12).
- **Parity:** `GoldenEngineTests` replays the server's recorded games ply for ply, and `PuzzleParityTests` replays every bundled puzzle against its `expect` block. `PuzzleFixtureTests` fails when the bundle and the captured catalogue disagree, which means the sync script is due.
- **Fixtures:** `scripts/capture_puzzle_fixtures.sh` captures the puzzle routes from the docker server with one fresh guest. It rewrites the daily fixtures so they hold a lesson puzzle's position, never a daily answer.
- **Where the code is:** the format, the attempt state machine (`PuzzleRun`, a port of the web's `puzzle-session.ts`) and the wording are in `SquareOffCore/Puzzles`; progress, the streak, cached dailies and the offline attempt queue are in `Services/PuzzleCenter.swift`; the screens are in `Features/Puzzles`.
- **Endgames play out:** after a wrong move the game is played to the last cell from the puzzle's `refutations`, and after the right move from its `solution_line` (web repo, 2026-12-04); the result then says how the game ended. The attempt is recorded when the answer is played, before the play-out. A puzzle without the field ends at the answer, so the bundled packs must come from a web commit that has it (`manifest.json`).
- **Daily reminder:** Profile › Preferences. A local notification, so it needs notification permission but no push service (`Services/DailyReminder.swift`).

## Friends

Friends, presence and invitations need a signed-in account; guests see a prompt to sign in. The contract is the web repo's `docs/todo/FRIENDS_AND_TURN_BASED.md`.

- **One polled route.** `SocialCenter` (`Services/SocialCenter.swift`) polls `GET /inbox` at the pace the server asks for while the app is in front. That poll is also the presence heartbeat, so it stops in the background and the player then reads as offline. It drives the Friends tab badge and the online dots.
- **Routes with a low limit are cached.** The add-me code and the block list are fetched once per account (60 calls an hour on the server).
- **The mock backend has a cast** (`MockSquareOffAPI+Social.swift`): the demo account starts with two friends and one request; `zoe` accepts at once, the others never answer; `noa`'s add-me code is `ABCDEFGHJK`.
- **Fixtures:** `scripts/capture_social_fixtures.py --password <local test password>` captures the routes between the two local test accounts, `friend_blue` and `friend_red`, and filters every list down to those two, so no other player lands in this repo. It needs `websockets` (the backend's venv has it) to host the room for the live invitation.
- **Live test through the real client:** `SQUAREOFF_LIVE_API=1 SQUAREOFF_TEST_PASSWORD=<it> swift test --filter LiveSocial` (in `Packages/SquareOffKit`).

## Turn-based games and push

Turn-based games are between friends, with the server as the referee.

- **The board is replayed, never stored.** The game object has participants and a turn list and no scores; `TurnBasedGame.replay()` rebuilds the position through the rules engine. A tap selects a tile, Confirm sends it with the number of moves this device has seen, and the server's answer replaces local state (`Features/TurnBased/TurnBasedGameSession.swift`). Any refusal shows its reason and reloads.
- **Polling.** While the opponent is to move, the game is asked "anything since ply N?" every 5 s when they are online and every 30 s otherwise. While it is this player's move nothing is polled.
- **Push** (`Services/PushCenter.swift`). Permission is asked on the first challenge sent or accepted. The token is registered for the signed-in account (`sandbox` in Debug builds, `production` otherwise) and removed before sign-out. A tap is routed by the payload's `type` and ids, not by its `url`. The app icon's badge follows the inbox.
- **Trying a push on the simulator:** allow notifications in the app, then
  ```bash
  xcrun simctl push booted com.novastrada.squareoff payload.json
  ```
  with `{"aps":{"alert":{"title":"Your move","body":"mia moved. It is your turn."},"sound":"default"},"type":"your_move","game_id":4002}`.
- **The mock's cast plays back:** they accept a challenge and answer a move about four seconds later, and `sam_plays` never moves, so a "their move" game stays put.
- **Fixtures:** `scripts/capture_correspondence_fixtures.py --password <local test password>` plays three short games between the two local test accounts.
- **Live test through the real client:** `SQUAREOFF_LIVE_API=1 SQUAREOFF_TEST_PASSWORD=<it> swift test --filter LiveTurnBased`.
- **What needs the owner before a signed build:** `docs/app-store/release-1.3.md`.

## Command line

`xcode-select` on this machine may point at the Command Line Tools, which lack `xcodebuild`, `simctl` and the Swift Testing module. Either run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` once, or prefix commands with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate                                    # after editing project.yml or adding files
xcodebuild -project SquareOff.xcodeproj -scheme SquareOff \
  -destination 'platform=iOS Simulator,name=iPhone 17' build test
```

## Layout

```
SquareOff/                App target (SwiftUI)
  App/                    Entry point, AppModel, theme tokens + primitives, toasts, starfield
  Services/Backend        BackendConfiguration + Backend (mock | live), token stores, identities,
                          AccountStore, ServerGameRecorder, ServerCPUMoveProvider
  Features/Play           Home (logo, Start game / Online match, Continue card, self-playing board), PlayView + PlaySetupModel
  Features/Game           GamePresenting, GameSession (local), board (flip / spins / shape draw-on), chrome, sheets
  Features/Online         RoomCoordinator (lobby), OnlineGameSession, OnlineConnection, OnlinePanel, WaitingRoomView
  Features/Learn          Accordion rulebook with the web's 13 scripted demo boards
  Features/Puzzles        Learn tab root, lesson tracks, the puzzle player (laid out like a game), the daily
  Features/Friends        Friends tab, add-me link sheet, report sheet, live-invitation prompt, waiting-room invites
  Features/TurnBased      Turn-based game session and screen, challenge sheet, the games sections in Friends
  Features/Profile        Auth card, profile rows + inline edit, StatsView (donut, filters, history), ReplayView
  Services/               SoundPlayer (SFX), MusicPlayer (loop), LocalGameStore (Continue game),
                          PuzzleCenter (progress, streak, attempt queue), DailyReminder (local notification),
                          SocialCenter (inbox polling, friends, invitations, game lists),
                          PushCenter (permission, device token, tap routing)
Packages/SquareOffKit/
  SquareOffCore           Rules engine + CPU/ (port of server/src/routes/model.py)
  SquareOffNet            REST contract (Live + stateful Mock), MatcherAPI, WS/ (wire types, Game bridge,
                          GameSocket, LiveGameSocket, MockRoomServer with bots, MockMatcherAPI)
SquareOffTests/           App-level tests (session flow, recorder, account store, online rooms)
scripts/                  trust-mkcert-simulator.sh, capture_ws_fixtures.py
project.yml               XcodeGen spec. Run `xcodegen generate` after adding/removing files
docs/UI_RESEARCH.md       Research, decisions, server contract notes
```

Wireframes: https://claude.ai/artifact/NG8NSVMUej4QsuT3wZSVY4
