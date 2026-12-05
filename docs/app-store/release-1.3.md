# Release 1.3: turn-based games and push notifications

**1.3.0 is the first release after 1.0 and ships all three features together:** puzzles (planned as 1.1), friends (planned as 1.2) and turn-based games with push. 1.1 and 1.2 are not released on their own. The three PRs were merged into `main` on 2026-12-04. It also has the endgame play-out the web added that day (PR #12): after the right move in an endgame puzzle the rest of the game is played and the result says how it ended.

Nothing here is submitted yet. 1.3 can only go to review after the web repo's `develop` (puzzles, friends, turn-based routes, the notification sender) is deployed to production, with `/puzzles/*`, `/friends/*` and `/game/*` live in the AASA file.

The combined store text for the single release is in `metadata/en-US/` (`release_notes.txt`, `description.txt`, `promotional_text.txt`), and the review notes in `review-notes.md`.

## What only the owner can do

1. **Push Notifications capability on the App ID** `com.novastrada.squareoff` (developer.apple.com › Identifiers). `make archive` signs automatically with `-allowProvisioningUpdates`, so the first signed archive or `make phone` of this branch will ask Xcode to turn the capability on by itself. Do it by hand first if you would rather decide when.
2. **Regenerate the "Square Off App Store" provisioning profile** after the capability is on, and install it. `ExportOptions.plist` signs the export manually with that profile; the old one has no push entitlement, so the export fails until it is replaced.
3. **An Apple push key (`.p8`) for the server**, with its key id and the team id in the server's settings, and the server's topic set to `com.novastrada.squareoff`. The server's sender has only been run against a fake client so far.

All three are done. Steps 1 and 2 on 2026-12-02; `make release-check` and `make export-check` pass. Step 3 on 2026-12-03: the key is on the server and named in its settings, and takes effect when the web is deployed.

Two checks, both with the Mac unlocked and an Apple account signed in under Xcode › Settings › Accounts:

- `make release-check` archives and checks the archive. The archive is signed for development (automatic signing), so its `aps-environment` reads `development`; the check only requires that push is present there and that `SquareOff.entitlements` asks for `production`.
- `make export-check` exports with the "Square Off App Store" profile and checks the build that would be uploaded: `aps-environment` `production` and not debuggable. It uploads nothing. `make testflight` runs it first.

Xcode opens a downloaded `.mobileprovision` as a document without installing it. Install profiles with Xcode › Settings › Accounts › Download Manual Profiles.

## App Privacy

- **Device ID:** the push token is sent to our server and linked to the account, for app functionality (notifications). `PrivacyInfo.xcprivacy` in this branch declares it (`NSPrivacyCollectedDataTypeDeviceID`, linked, not used for tracking). Add "Device ID" with the same answers to App Privacy in App Store Connect before submitting, so the label matches the manifest.
- The token is removed from the server when the player logs out on that device, and when the account is deleted.
- The privacy policy page in the web repo's `develop` already covers friends, blocks, reports, notifications and the device token, so it goes live with the web deploy.

## Before submitting

Web first:

- [ ] Web `develop` merged and deployed to production; the backend log shows the notification loop started with push on.
- [ ] `https://app-site-association.cdn-apple.com/a/v1/square-off.com` lists `/puzzles/*`, `/friends/*` and `/game/*` (Apple's copy can lag behind the deploy).
- [ ] The 1.0 build still works against production: sign-in, an online room, recent games.

Build (on `main`, Mac unlocked, an Apple account in Xcode › Settings › Accounts):

- [x] `make test`: 411 passed, 0 failed, 10 skipped (2026-12-04, with the endgame play-out of PR #12).
- [x] `make release-check` and `make export-check`: pass for 1.3.0 (1), production push, not debuggable (2026-12-04).
- [x] Every puzzle production serves (260, with 39 play-out lines) replays in the Swift engine; the bundled lesson packs are identical to the deployed ones (2026-12-04).
- [x] Build 1 uploaded to TestFlight on 2026-12-04, tag `v1.3.0-b1`.
- [x] Build 2 uploaded on 2026-12-05, tag `v1.3.0-b2`. Build 1 stopped when a notification was tapped (the app answered the system from a background thread); fixed in `NotificationRouter`. Run `make bump` before any further upload of this version.

On phones, with the TestFlight build (it only talks to production):

- [ ] `testflight-what-to-test.txt`, steps 9 to 14, on two phones with two accounts. Step 13 is the first real push.
- [ ] Steps 1 to 8 once more, to confirm nothing from 1.0 moved.

App Store Connect, version 1.3.0:

- [ ] What's New, description and promotional text from `metadata/en-US/`.
- [ ] Review notes from `review-notes.md`, with the placeholders filled. That needs a second production account that is already the demo account's friend, and a turn-based game between them with the demo account to move. Use seven days per move so it does not run out during review.
- [ ] App Privacy: add Device ID (`app-privacy.md`).
- [ ] Age rating: answer the questionnaire again (`age-rating.md`).
- [ ] Screenshots, if wanted: `make screenshots` adds `09-puzzle`, `10-friends` and `11-turn-based`.
- [ ] Select the TestFlight build that passed the phone checks and submit it. No re-archive for submission.
