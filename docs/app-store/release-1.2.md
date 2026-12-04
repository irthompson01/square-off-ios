# Release 1.2: friends, presence and live invitations

**Not released on its own:** friends ship inside 1.3.0, and the combined store text and checklist are in `release-1.3.md`. This file is kept for the feature's notes.

Nothing here is submitted. 1.2 can only go out after the web repo's friends routes are deployed to production, with `/friends/*` live in the AASA file.

## What's New (App Store Connect, en-US)

```
Play with friends.

• Add friends by username, or send them your add-me link.
• See who is online, and invite a friend straight into your room.
• Change your username and add a display name.
• You stay in control: every request needs your yes, and you can remove, block or report a player at any time.
```

## Review notes to add (guideline 1.2, user-generated content)

- **What players can see of each other:** a username, an optional display name, a colour and whether the player is online. There is no chat and no free text between players.
- **Friend requests** need the other player's consent; a declined request is not announced to the sender.
- **Block:** Friends › a friend's "…" menu › Block. The player is removed from your friends, can no longer send requests or invitations, and is not told.
- **Report:** the same menu › Report, with a reason (harassment, offensive name, cheating, spam, other) and an optional note. Reports go to the Square Off admins, who can deactivate an account.
- **Presence** can be turned off: Profile › Preferences › "Show when I'm online".
- **To try it with the demo account:** REVIEW_FRIEND_STEPS (a second account that is already a friend of the demo account, or a username to add).
- Usernames and display names are checked against a blocklist on the server.

## App Privacy and age rating

- **App Privacy:** no new data type. Friend lists, blocks and reports are "Other User Content" and "User ID", linked to the account and used for app functionality, both already declared in `PrivacyInfo.xcprivacy` and in App Store Connect. Presence is not stored: it lasts about a minute and a half after the app was last in front.
- **Age rating:** answer the questionnaire again. Players can now find each other by exact username and exchange requests and game invitations. There is still no chat, no media and no public posting, so "User-Generated Content" stays limited to usernames, display names, and report and feedback text. `docs/app-store/age-rating.md` holds the 1.0 answers.
- **Privacy policy:** it has to mention friends, blocks, reports and the online indicator before this ships.

## Before submitting

- [ ] Web: friends routes deployed to production; `/friends/*` in the AASA file.
- [ ] A second production account for the reviewer's friend flow, and the placeholder above filled in.
- [ ] Privacy policy updated; age-rating questionnaire re-answered.
- [ ] `make bump BUILD=<n>` (version is already 1.2.0), `make release-check`, `make testflight`.
- [ ] On two phones, against production: add by username, add by link from Messages, accept, see the green dot, invite into a room and join, block, report, change the username.
