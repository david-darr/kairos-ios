# Chat media and calls coverage

Photos, videos and files in a chat (a model chat and a bot chat), and calls to bots. Pictures:
`Tools/screens/chat-media-calls.txt` (`-kDebugView chat.media-<name>` and `native.call-<name>`).
The checks pages (`chat.media-checks`, `native.call-checks`) stand in for unit tests, since this project
has no test target.

## Photos, videos and files

| Feature | Where | State |
|---|---|---|
| Pick photos and videos, several at once, no library permission | + sheet, Photos (`ChatMediaPickers`, the system photo picker) | Built. Needs a real phone to try with a real library |
| Take a photo or a short video | + sheet, Camera (shown only where there is a camera) | Built. The simulator has no camera |
| Pick files | + sheet, Files (`fileImporter`) | Built |
| Chips in the composer, removable | `StagedStrip` in both composers (`media-composer`, `media-model`) | Built, pictured |
| Upload progress, then send | A ring on each chip; Send waits until every file is up (`AttachmentTray`) | Built, pictured, checked |
| A failed upload | Red edge and Retry on the chip, a toast saying why; the message is held back | Built, pictured, checked |
| Size limits said plainly | `AttachmentRules`: 10 files, 25 MB a file or video, pictures 10 MB, 4 pictures and 15 MB of pictures a message (the desktop's own numbers) | Built, checked |
| Pictures the desktop can read | HEIC and other types redrawn as JPEG, long side at most 2560 (`MediaPrep`) | Built, checked |
| The sent message shows its media | `SentMedia`: tiles (up to 4, then +N), videos with their first frame and a play badge, files as chips with size (`media-sent`) | Built, pictured |
| Open it full screen | `FileViewer` in a full-screen cover with Close; videos play in the system preview | Built. Playback needs a real phone or a real file |
| The + sheet's other tools | Browse, Use my computer, Design, Document, Background, Skill put their opening words in the composer | Built (they did nothing before) |

## Calls

| Feature | Where | State |
|---|---|---|
| Call a bot from its chat | Call in the bot chat's header; the call belongs to that conversation | Built. Audio needs a real phone |
| Connecting, connected | `CallScreenState` (`call-connecting`, `call-live`); CallKit and the Live Activity say connected only once the voice is open | Built, pictured, checked |
| The right name and face | CallKit is told the bot's name; a ring answered from a link shows the desktop's bot, never a sample one | Built, checked |
| Mute, speaker | Keys on the call screen; the speaker key now really returns the sound to the earpiece and follows the system's speaker key | Built. Needs a real phone |
| Hang up, ended from the other side | `CallCenter.endCall`, `endFromCall(failure: nil)` | Built, checked (the pretend call) |
| Can't connect, or can't go on | The screen stays: "Call failed", why, Try again, Close (`call-failed`) | Built, pictured, checked |
| No stuck call or Live Activity | A failed call ends CallKit at once; every call activity ends with the call, and any left from an earlier launch is ended at start | Built. Needs a real phone to see |
