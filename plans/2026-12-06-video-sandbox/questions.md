# Video sandbox: open questions

The questions of what users see in steps 6 and 7; the steps before them do not depend on them. Each was shown to ep on 6 Dec as built as recommended, without an objection; steps 6 and 7 build the recommended option.

## Q1. Desktop: a system where the helper cannot be restricted (step 6)

Shown to ep on 6 Dec as built as recommended; no objection.

What is open: what a desktop user sees for a video from others when the operating system refuses the restriction of the helper process, such as a Linux kernel without seccomp filters or a policy that forbids AppContainers.

Around it: D3 decodes videos from others in a separate process restricted by the operating system; R1 promises that they reach no decoder in the app's own process.

| Option | Who sees what, and when |
|---|---|
| (a) recommended: the video shows as a file | Desktop users on such a system, when they open a chat with a video from others: a file to save or to open in another app; the promise of R1 holds on every system |
| (b) the helper runs without the restriction | The same users: the video plays as on other systems; the decoder runs in a separate process with the user's rights |
| (c) the app decodes it in its own process | The same users: the video plays; R1 does not hold on that system |

## Q2. A sent video that cannot be converted (step 7)

Shown to ep on 6 Dec as built as recommended; no objection.

What is open: what is sent when the conversion to 720p at 2 Mbps fails: HDR video on Android 8 and 9, a codec the device cannot decode, an error of the encoder.

Around it: D10 sends every video at 720p and 2 Mbps without a choice; D9 keeps only picture, sound and rotation.

| Option | Who sees what, and when |
|---|---|
| (a) recommended: the original picture and sound are sent, with only picture, sound and rotation, and the sender sees that it was not reduced | The sender: the video is sent, at its original size, with a notice; recipients: a large download |
| (b) the video is not sent, and the sender is offered to send it as a file | The sender: a refusal; recipients: the file with its name, location and dates, as D9 states for files |

## Q3. When a sent video is converted (step 7)

Shown to ep on 6 Dec as built as recommended; no objection.

What is open: when the conversion runs and what the sender sees meanwhile; it takes seconds per minute of video on phones and 11 to 45 seconds per minute on a 2-core desktop.

Around it: iOS converts today while the video is picked, with a spinner in the composer; the core sends only finished files.

| Option | Who sees what, and when |
|---|---|
| (a) recommended: on pick, with progress on the attached video; the sender can type, removing the attachment cancels, Send waits for the end | Every sender of a video: the attachment fills as it converts; a long video delays Send |
| (b) the message is sent at once and shows "preparing" in the chat until the upload starts | Every sender: no wait in the composer; the item waits in the chat; a change of the core's sending of files |
| (c) a dialog with progress that blocks the chat | Every sender: the chat is blocked during the conversion |
