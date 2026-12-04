# App Review Information › Notes (paste as is, fill the placeholders)

Square Off is a turn-based strategy board game. Everything below can be tried without an account; the demo account is for the signed-in screens.

**Demo account (production):** email `DEMO_EMAIL`, password `DEMO_PASSWORD`. Log in under Profile › Log in. It has played games, so Stats, Replays and Recent games are populated.

**Guest play needs no account.** Play › vs Computer, Pass & Play and Online all work signed out; guest games are recorded under an anonymous device session and move to the account the first time that device logs in, so Stats and Replays include them.

**Computer opponents.** Levels 1–6 run on the device. Levels 7 (Grandmaster) and 8 (Impossible) ask our own server at square-off.com for each move and need a network connection; if the server cannot be reached the app falls back to Level 6 on the device and tells the player. No third-party AI service is involved.

**Online rooms.** Play › Online › Create gives a five-digit room code and a share link (https://square-off.com/guest/<code>). On a second iPhone with the app installed the link opens the app directly (universal link); without the app it opens our web client, so phone and browser players share rooms. Quick match pairs two waiting players.

**Sign in with Apple** is offered next to Google, GitHub and email/password (guideline 4.8).

**Creating a password account.** The form is native. Because sign-up requires an anti-bot check (Cloudflare Turnstile) that only renders on our own domain, the small widget under the form is a web view of https://square-off.com/turnstile; nothing else about sign-up or sign-in uses a web view. After submitting, the account is pending until the link in the confirmation email is opened; that link opens the app's verification screen (universal link).

**Account deletion.** Profile › Manage account › Delete account, two confirmations, then `POST /api/account/delete` removes the account; accounts created with Sign in with Apple re-authorise so the server can revoke the Apple token (guideline 5.1.1(v)).

**Puzzles (new in 1.3).** Learn › Lessons has 80 puzzles that ship in the app; Learn › Daily puzzle is one puzzle a day from our server. Neither needs an account. A guest's progress follows the account at sign-in, like guest games do.

**Friends (new in 1.3; guideline 1.2, user-generated content).** Friends are for signed-in players.
- What players can see of each other: a username, an optional display name, a colour and whether the player is online. There is no chat and no free text between players.
- A friend request needs the other player's consent. A declined request is not announced to the sender.
- Block: Friends › a friend's "…" menu › Block. The player is removed from your friends, can no longer send requests or invitations, and is not told.
- Report: the same menu › Report, with a reason (harassment, offensive name, cheating, spam, other) and an optional note. Reports go to the Square Off admins, who can deactivate an account.
- The online indicator can be turned off: Profile › Preferences › "Show when I'm online".
- Usernames and display names are checked against a blocklist on the server.

**Turn-based games (new in 1.3).** Between friends only, one move at a time, with one, three or seven days per move. A player who runs out of time loses; a game given up before both players have moved does not count.

**To try friends and turn-based games:** the demo account is already friends with `REVIEW_FRIEND_USERNAME`, and a turn-based game against that account is in progress with the demo account to move: Friends › Your move. To send a request instead, Friends › Add a friend and enter `REVIEW_SECOND_USERNAME`.

**Notifications.** The app asks for permission the first time the player sends or accepts a turn-based challenge, or turns on Profile › Preferences › "Daily puzzle reminder" (a local notification). It never asks at launch. Each kind of push can be switched off in Profile › Preferences › Notifications.

**Feedback form** (Profile › Send feedback and the in-game menu) posts to our server; a contact email is optional.

**Privacy.** No ads, no purchases, no analytics SDKs, no tracking. Data collected: email, display name, user id (an anonymous id for guests), gameplay records, friend lists, blocks and reports, feedback text, and, if notifications are allowed, the device's push token. Privacy policy: https://square-off.com/privacy. Support: https://square-off.com/support.

**Contact for review:** REVIEW_CONTACT_NAME, REVIEW_CONTACT_PHONE, REVIEW_CONTACT_EMAIL.
