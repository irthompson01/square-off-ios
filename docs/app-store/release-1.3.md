# Release 1.3: turn-based games and push notifications

Nothing here is submitted. 1.3 can only go out after the web repo's turn-based routes and its notification sender are deployed to production, with `/game/*` live in the AASA file and Apple push delivery working end to end.

## What only the owner can do

These three are the reason a signed build of 1.3 has not been made yet.

1. **Push Notifications capability on the App ID** `com.novastrada.squareoff` (developer.apple.com › Identifiers). `make archive` signs automatically with `-allowProvisioningUpdates`, so the first signed archive or `make phone` of this branch will ask Xcode to turn the capability on by itself. Do it by hand first if you would rather decide when.
2. **Regenerate the "Square Off App Store" provisioning profile** after the capability is on, and install it. `ExportOptions.plist` signs the export manually with that profile; the old one has no push entitlement, so the export fails until it is replaced.
3. **An Apple push key (`.p8`) for the server**, with its key id and the team id in the server's settings, and the server's topic set to `com.novastrada.squareoff`. The server's sender has only been run against a fake client so far.

Steps 1 and 2 were done on 2026-12-02, and `make release-check` and `make export-check` pass on this branch. Step 3 (the key in the server's settings) is still open.

Two checks, both with the Mac unlocked and an Apple account signed in under Xcode › Settings › Accounts:

- `make release-check` archives and checks the archive. The archive is signed for development (automatic signing), so its `aps-environment` reads `development`; the check only requires that push is present there and that `SquareOff.entitlements` asks for `production`.
- `make export-check` exports with the "Square Off App Store" profile and checks the build that would be uploaded: `aps-environment` `production` and not debuggable. It uploads nothing. `make testflight` runs it first.

Xcode opens a downloaded `.mobileprovision` as a document without installing it. Install profiles with Xcode › Settings › Accounts › Download Manual Profiles.

## What's New (App Store Connect, en-US)

```
Play a friend one move at a time.

• Turn-based games: challenge a friend, make your move, and come back when they have made theirs. One, three or seven days per move.
• Notifications for your move, new challenges and friend requests. You choose which ones.
• Your games sit in the Friends tab: your move, their move, and finished.
• Rematch with one tap.
```

## Review notes to add

- **Turn-based games** are between friends only. A player who runs out of time loses; a game given up before both players have moved does not count.
- **Notifications:** the app asks for permission the first time the player sends or accepts a challenge, not at launch. Each kind can be switched off in Profile › Preferences › Notifications.
- **To try it with the demo account:** REVIEW_TURN_BASED_STEPS (a game already in progress against a second account, with the demo account to move).

## App Privacy

- **Device ID:** the push token is sent to our server and linked to the account, for app functionality (notifications). `PrivacyInfo.xcprivacy` in this branch declares it (`NSPrivacyCollectedDataTypeDeviceID`, linked, not used for tracking). Add "Device ID" with the same answers to App Privacy in App Store Connect before submitting, so the label matches the manifest.
- The token is removed from the server when the player logs out on that device, and when the account is deleted.
- The privacy policy has to mention notifications and the device token.

## Before submitting

- [ ] The three owner steps above.
- [ ] Web: turn-based routes and the notification sender deployed; `/game/*` in the AASA file.
- [ ] App Privacy in App Store Connect: Device ID, matching the manifest. Privacy policy updated.
- [ ] `make bump BUILD=<n>` (version is already 1.3.0), `make release-check`, `make export-check`, `make testflight`.
- [ ] On two phones, against production: challenge, accept, play both sides, get "your move" with the app closed, tap it and land in the game, let a deadline reminder arrive, resign, rematch, log out and confirm no more pushes arrive.
