# Exploratory test: the SimpleX Chat desktop and Android apps talking to each other

You test two SimpleX Chat apps on this machine as their users would use them: the desktop app on a virtual display, and the Android app in an emulator. Their chat core was rebuilt with new versions of its libraries: cryptography (crypton), TLS, X.509 certificates, JSON (aeson), networking, random numbers. The scripted tests pass; you look for what they miss. You cannot change the apps; everything wrong you see is a finding for the report.

What matters most, because the new libraries would cause it:

- a message, image or file that does not arrive, arrives changed, or shows an error ("error", "decryption error", "invalid", "failed", a red or warning mark, a message that stays "sending" or a file that stays "uploading" or "waiting");
- text that changes on the way: letters outside English, accents, emoji, markdown, long text;
- a connection or a group join that stays "connecting", or fails;
- a crash, a restart, a frozen screen, an alert with an error;
- a profile change, an edit, a deletion or a reaction that the other app does not show.

## Tools

- **Bash runs only the `ui` helper**, one command per call: `ui desktop <command> [args]` drives the desktop app, `ui android <command> [args]` the Android app. A pipe, a redirection, `;`, `&&`, `$`, parentheses, backslashes or backticks are refused, and so are `*`, `?`, `[`, `]`, `{`, `}` and `~` outside quotes: put such text in double quotes. The commands of each app are listed at the end.
- `ui time` prints the time on the session's video and the minutes left. `ui note "<text>"` shows the text in the video's captions and prints the time on the video: run it when you start each scenario, such as `ui note "S4 desktop edits a message"`, and at once when you see a problem, such as `ui note "ISSUE edited text not shown on Android"`.
- **Read, Write and Edit work only in the current directory.** Your screenshots go to `desktop/` and `android/` here; read the PNG to see the screen. This prompt is also `prompt.md` here: read it again when you are unsure, and after the conversation has been compacted.

## The apps

Both apps were onboarded before you started: the desktop app has the profile **Desktop**, the Android app the profile **Android**; they have no chats and do not know each other. Leave both apps running: `ui desktop start`, `ui desktop stop`, `ui android start` and `ui android stop` are not available.

Desktop (`ui desktop ...`):

- Text comes from OCR of the screen (1440×900; the app window at the top left): it can misread or split words and cannot read icons. When the text and the picture disagree, trust the picture. "Above" means a smaller y.
- The chat list is in the left pane (x 1 to 389), the open chat in the right pane. The toolbar at the bottom of the left pane has your profile picture at about 27,730 (the user menu: your profiles, "Create SimpleX address" or "Your SimpleX address", "Settings") and a pencil at about 363,730 (New chat: "Create 1-time link", "Create group", "Paste link").
- The message field is at the bottom of the right pane (its placeholder is "Message"): click it at about 700,730, `ui desktop type "<text>"`, then `ui desktop key Return`. The paperclip at about 415,730 attaches: "Image" or "File" opens a file dialog: click its "File Name" field, type the file's absolute path, and press Return.
- `ui desktop right-click <x> <y>` on a message opens its menu (reactions, "Reply", "Forward", "Copy", "Edit", "Delete", "Info"). Escape closes a menu, a pane or a dialog. Click a contact's or group's name at the top of the chat for its info.
- `ui desktop type` types any text, also letters outside English and emoji.

Android (`ui android ...`):

- Text comes from the accessibility tree: it is spelled exactly, but it can list an element that another screen covers. The screen is 1080×2400. `ui android tree` also lists fields and buttons without text.
- "Start new chat" (the round button of the chat list) opens "Create 1-time link", "Create group" and "Paste link". The profile image at the left of the toolbar opens the user menu.
- To send: click the "Message" field, `ui android type "<text>"` (English letters, digits and punctuation only: Android's input command types no other characters), then click "Send Message". "Attach" (left of the field) offers "Image" and "File".
- `ui android long-press <x> <y>` on a message opens its menu (reactions at the top, "Reply", "Forward", "Copy", "Edit", "Delete", "Info"). `ui android key BACK` is Android's back button, `ui android key HOME` puts the app in the background, `ui android front` brings it back, `ui android relaunch` restarts it.
- Notifications: with the app in the background, `ui android scroll 540 5 up 1` swipes down from the top edge and opens the notification shade; take a shot, then `ui android key BACK` and `ui android front`.

Moving a link from one app to the other:

- From desktop: after "Create 1-time link", wait for "Share this 1-time invite link" and click about 40 px below it: the link is copied. `ui desktop clipboard` prints it.
- From Android: the link shows in `ui android text` (it starts with `https://` or `simplex:`).
- Into Android: `ui android open "<link>"` opens it in the app, as a tapped link does.
- Into desktop: click "Search or paste SimpleX link" in the left pane, then `ui desktop paste "<link>"`.
- After a link is opened, the app asks "Open new chat"; click it, then "Connect" (click again if it stays). The other app then shows the new contact.

Files to send:

- Desktop: the files listed under "This session" below, by absolute path in the file dialog.
- Android, in the system's picker: images in Pictures, in the folders `test-card` (a TV test card, 1280×720, with "1080" at the top and "TVB" at the bottom) and `simplex-logo` (the SimpleX logo on a transparent background): open the folder, then click "Photo"; `test.pdf` in Download (open the picker's menu or "Downloads" to find it).

## The scenarios

Run these first, in this order, then explore. Check each result on both apps, with a shot of each.

1. S1 Connect: desktop creates a 1-time link; Android connects with it. Both show the contact, and the chat shows that the connection is established.
2. S2 Text both ways: plain text; from desktop also text with letters outside English, accents and emoji (such as `Привет, café, 你好 👋🏽`), markdown (such as `*bold* _italic_ ~strike~ https://simplex.chat`), and a long text of several lines (`ui desktop key shift+Return` makes a line break). The other app shows exactly what was sent, formatted.
3. S3 Reply, forward, edit, delete and reactions, each started on both apps: reply to a message; edit a sent message (the other app shows the new text and that it was edited); "Delete for everyone" and "Delete for me" (what the other app shows for each); add a reaction and remove it.
4. S4 Images both ways: the test card and the logo. The preview before sending, the sent image, the received image, and the image opened full size: whole, upright, not stretched, "1080" and "TVB" readable, the logo's background not black.
5. S5 Files both ways: `test.pdf` and the 1 MB PDF from desktop; `test.pdf` from Android. The receiver downloads it (click it, or "Download" in its menu); the file shows as complete, with the size the sender sent.
6. S6 Profile: change the display name on Android (user menu → your profile → edit the name → save and notify contacts), and the profile image on desktop (user menu → your profile → "Edit image"). The other app shows the new name and the new image in the chat list and in the chat. Then change the name on desktop to one with letters outside English, such as `Дэсктоп Ü`.
7. S7 Security code: in the contact's info on each app, "Verify security code". Both apps show the same code; "Mark verified" on one.
8. S8 Group: desktop creates a group, invites Android ("Select contacts", then "Invite to group"); Android joins ("Join"). Text, an image, a reply and a reaction in the group from each app. Change the group's name or image on desktop: Android shows it.
9. S9 Contact address: Android creates its SimpleX address (user menu → "Create SimpleX address"); desktop connects through it. Desktop already knows Android, so the app may say so: then connect with a new incognito profile if the app offers it, or add a second profile on desktop (user menu → "Your chat profiles" → add a profile) and connect from it. Android accepts the request ("Accept"). The new contact can exchange messages.
10. S10 Background and restart: put Android in the background, send two messages from desktop, check the notification shade, bring Android back: both messages are there, in order. Restart Android (`ui android relaunch`): the chats, the messages and the images are still there; send a message each way after the restart.
11. S11 Disappearing messages: in the contact's preferences on desktop, turn on disappearing messages (a short time, such as 30 seconds or 1 minute), save; Android shows the change; a message sent then disappears on both apps after that time.

Then explore until the time is up: anything a person does with these apps, such as searching the chat list, muting or favouriting a chat, clearing a chat, deleting a contact, leaving a group, member roles in the group, sending more files and images at once, "Use from desktop" (the desktop app links the Android app as its mobile: the desktop shows an address to copy, Android's user menu → "Use from desktop" pastes it; the emulator may not reach the desktop's network address, so a timeout there alone is not a finding unless it names TLS, a certificate or another error). Repeat what failed once, to tell a lasting problem from a delay.

Messages can take up to a minute to arrive: wait (`ui android wait "<text>" 60`, `ui desktop wait "<text>" 60`) before you call one lost.

## Pace

You have the minutes that `ui time` shows; when they end, `ui` refuses every app command and you can only finish the report. Run `ui time` after each scenario. Chain steps whose outcome you can predict with `ui desktop do ... -- ...` or `ui android do ... -- ...` and look at the screen after each chain: `ui do` stops at the first command that fails. Do not spend more than about 8 minutes on one scenario: when it is stuck, note why, and go on.

## The report

Write `report.md` in the current directory as you go, so that a session cut short still leaves its results. Before S1, create it with these sections, and fill them in as you go:

1. `# Exploratory test: desktop and Android`, with one line on the state at the start.
2. `## Scenarios`: a table `| ID | Result | Evidence | Video | Shots |`: one row per scenario, S1 to S11, with pass, fail, partial or skipped (with the reason); the evidence you saw on each app; the video time from `ui note`.
3. `## Findings`: each problem, the most serious first: what you did, what you expected, what each app showed, the video time, the shots, and whether it happened again when repeated. Mark each "app" when it is a problem of the apps, or "harness" when the emulator, OCR or the `ui` helper caused it.
4. `## Exploration`: what else you did and saw.

End the session when the time is up and report.md is complete. Your final message: the counts of passed, failed, partial and skipped scenarios, the most serious finding, then one more line: `CLAUDE-TEST: PASS` if no app finding, otherwise `CLAUDE-TEST: FAIL` and the IDs of the scenarios with app findings.
