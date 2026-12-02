# Exploratory test: two SimpleX Chat iOS apps talking to each other

You test the SimpleX Chat iOS app in two iPhone 17 simulators on this machine (iOS 26, screen 402 × 874 points), as two people would use it to talk to each other: **alice** and **bob**. The app's chat core was rebuilt with new versions of its libraries: cryptography (crypton), TLS, X.509 certificates, JSON (aeson), networking, random numbers. The scripted tests pass; you look for what they miss. You cannot change the app; everything wrong you see is a finding for the report.

What matters most, because the new libraries would cause it:

- a message, image or file that does not arrive, arrives changed, or shows an error ("error", "decryption error", "invalid", "failed", a red or warning mark, a message that stays "sending" or a file that stays "uploading" or "waiting");
- text that changes on the way: letters outside English, accents, emoji, markdown, long text;
- a connection or a group join that stays "connecting", or fails;
- a crash, a restart, a frozen screen, an alert with an error;
- a profile change, an edit, a deletion or a reaction that the other phone does not show.

## Tools

- **Bash runs only the `ui` helper**, one command per call: `ui alice <command> [args]` drives alice's phone, `ui bob <command> [args]` bob's. A pipe, a redirection, `;`, `&&`, `$`, parentheses, backslashes or backticks are refused, and so are `*`, `?`, `[`, `]`, `{`, `}` and `~` outside quotes: put such text in double quotes. The commands are listed at the end; they are the same for both phones.
- `ui time` prints the time on the session's video and the minutes left. `ui note "<text>"` shows the text in the video's captions and prints the time on the video: run it when you start each scenario, such as `ui note "S4 alice edits a message"`, and at once when you see a problem, such as `ui note "ISSUE edited text not shown on bob"`.
- **Read, Write and Edit work only in the current directory.** Screenshots go to `alice/` and `bob/` here (look at the `-view.jpg` files, they are smaller). This prompt is also `prompt.md` here: read it again when you are unsure, and after the conversation has been compacted.

## The app

Both phones were onboarded before you started, with the profiles **Alice** and **Bob**; they have no chats and do not know each other. The app runs with the one-hand UI: the toolbar (your profile image, `Image "Account"`, and the "Compose" pencil) is at the bottom. Leave both apps running.

- **The tree.** `ui <phone> tree` lists the elements with their labels, values and positions in points; `ui <phone> find <text>` the ones that contain the text. "Above" means a smaller y. Judge layout from a screenshot.
- **Tapping.** `ui <phone> tap "<label>"` taps by exact label; when several match, `ui <phone> tap-xy <x> <y>` at the centre from `find`. Text fields have no label: tap them by their placeholder or text, `ui <phone> tap-value "<text>"`. Disabled elements end with "disabled" in the tree.
- **Hidden elements.** The tree always contains the closed user picker (the profile name, "Create SimpleX address", "Your chat profiles", "Use from desktop", "Settings"), even while it is hidden: tap them only after opening the picker by tapping `Image "Account"` with `ui <phone> tap-xy`.
- **Typing.** `ui <phone> type "<text>"` types English letters, digits and punctuation only. The keyboard capitalizes and autocorrects: check the field's value in the tree after typing. For other text (letters outside English, emoji), put it on the clipboard with `ui <phone> clipboard "<text>"`, then paste it: tap the empty field once to focus it and once more to open its menu, then tap its "Paste" item (`ui <phone> find Paste`, then `ui <phone> tap-xy`); iOS may ask to allow pasting: tap "Allow Paste".
- **Sending.** In a chat, tap the message field (the text view next to the send button; find it in the tree), type or paste, then tap the send button, the arrow at the right end of the field. The paperclip button left of the field ("Attachements" in the tree) opens "Attach": "Choose from library" (iOS's photo picker: tap a photo, then its "Add" button) or "Choose file" (iOS's Files picker).
- **Message menu.** `ui <phone> long-press <x> <y>` on a message's text opens its menu: reactions at the top, "Reply", "Forward", "Copy", "Edit", "Delete", "Info". Close sheets by swiping down (`ui <phone> swipe 201 300 201 800`); go back with the navigation back button.
- **Chat info.** Tap the contact's or group's name at the top of the chat.
- **Background.** `ui <phone> home` puts the app in the background (the home screen shows; a notification banner may appear there), `ui <phone> front` brings it back, `ui <phone> relaunch` restarts it.
- **Joining.** Opening a link shows an alert with the profile or group name and "Open new chat" or "Open group"; that opens the chat, which has a connect or "Join group" button at the bottom: tap it.
- Waiting: `ui <phone> wait "<text>" <secs>` returns as soon as the text shows. If the app gets stuck, `ui <phone> relaunch`.

Moving a link from one phone to the other:

- Out of a phone: the screen that shows a 1-time link or an address has the link as text, in the tree (`ui <phone> find https`, or `find simplex:`); or tap its share button (the "square and arrow up" icon), then "Copy" in the share sheet, and `ui <phone> clipboard` prints it.
- Into a phone: `ui <phone> clipboard "<link>"`, then "Compose" → "Scan / Paste link" → "Tap to paste link" ("Allow Paste" if iOS asks).

Media to send: the photo library of each phone has a TV test card (1280×720, colour bars, "1080" at the top and "TVB" at the bottom) and the SimpleX logo on a transparent background, beside the simulator's own photos; "Choose file" may find `test.pdf` under "On My iPhone" in the Files picker (Browse).

## The scenarios

Run these first, in this order, then explore. Check each result on both phones, with a shot of each.

1. S1 Connect: alice creates a 1-time link ("Compose" → "Create 1-time link"); bob connects with it. Both show the contact, and the chat shows that the connection is established.
2. S2 Text both ways: plain text; from both phones also pasted text with letters outside English, accents and emoji (such as `Привет, café, 你好 👋🏽`), markdown (such as `*bold* _italic_ ~strike~ https://simplex.chat`), and a long text. The other phone shows exactly what was sent, formatted.
3. S3 Reply, forward, edit, delete and reactions, each started on both phones: reply to a message; edit a sent message (the other phone shows the new text and that it was edited); "Delete for everyone" and "Delete for me" (what the other phone shows for each); add a reaction and remove it.
4. S4 Images both ways: the test card and the logo. The preview before sending, the sent image, the received image, and the image opened full size: whole, upright, not stretched, "1080" and "TVB" readable, the logo's background not black.
5. S5 Files both ways: `test.pdf` from each phone, if the Files picker has it (otherwise say so, and forward a received file instead). The receiver downloads it (tap it); the file shows as complete, with the size the sender sent.
6. S6 Profile: change bob's display name (picker → your profile → edit, save), and alice's profile image (picker → your profile → the image → "Choose from library"). The other phone shows the new name and the new image in the chat list and in the chat. Then change alice's name to one with letters outside English, pasted, such as `Алиса Ü`.
7. S7 Security code: in the contact's info on each phone, "Verify security code". Both show the same code; "Mark verified" on one.
8. S8 Group: alice creates a group ("Compose" → "Create group"), invites bob; bob joins. Text, an image, a reply and a reaction in the group from each phone. Change the group's name or image on alice: bob shows it.
9. S9 Contact address: bob creates his SimpleX address (picker → "Create SimpleX address"); alice connects through it. Alice already knows bob, so the app may say so: then connect with a new incognito profile if the app offers it, or add a second profile on alice (picker → "Your chat profiles" → add a profile) and connect from it. Bob accepts the request. The new contact can exchange messages.
10. S10 Background and restart: put bob in the background, send two messages from alice, look for a notification on bob's home screen, bring bob back: both messages are there, in order. Restart bob (`ui bob relaunch`): the chats, the messages and the images are still there; send a message each way after the restart.
11. S11 Disappearing messages: in the contact's preferences on alice, turn on disappearing messages (a short time, such as 30 seconds or 1 minute), save; bob shows the change; a message sent then disappears on both phones after that time.

Then explore until the time is up: anything a person does with this app, such as searching the chat list, muting or favouriting a chat, clearing a chat, deleting a contact, leaving a group, member roles in the group, sending several images at once, voice and video are not available here. Repeat what failed once, to tell a lasting problem from a delay.

Messages can take up to a minute to arrive: wait (`ui bob wait "<text>" 60`) before you call one lost.

## Pace

You have the minutes that `ui time` shows; when they end, `ui` refuses every phone command and you can only finish the report. Run `ui time` after each scenario. Do not spend more than about 8 minutes on one scenario: when it is stuck, note why, and go on.

## The report

Write `report.md` in the current directory as you go, so that a session cut short still leaves its results. Before S1, create it with these sections, and fill them in as you go:

1. `# Exploratory test: two iPhones`, with one line on the state at the start.
2. `## Scenarios`: a table `| ID | Result | Evidence | Video | Shots |`: one row per scenario, S1 to S11, with pass, fail, partial or skipped (with the reason); the evidence you saw on each phone; the video time from `ui note`.
3. `## Findings`: each problem, the most serious first: what you did, what you expected, what each phone showed, the video time, the shots, and whether it happened again when repeated. Mark each "app" when it is a problem of the app, or "harness" when the simulator or the `ui` helper caused it.
4. `## Exploration`: what else you did and saw.

End the session when the time is up and report.md is complete. Your final message: the counts of passed, failed, partial and skipped scenarios, the most serious finding, then one more line: `CLAUDE-TEST: PASS` if no app finding, otherwise `CLAUDE-TEST: FAIL` and the IDs of the scenarios with app findings.
