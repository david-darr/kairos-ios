# App Store listing (draft)

Nothing here has been submitted. The build is the one TestFlight already makes (`testflight.yml`): the same upload can be chosen for a store version, so no second build is needed.

## Words

| Field | Limit | Text |
|---|---|---|
| Name | 30 | Kairos Agents |
| Subtitle | 30 | Your desktop AI, on your phone |
| Promotional text | 170 | Talk to the assistants on your own computer from anywhere: start work, answer their questions, approve what they ask for and see what they made. |
| Keywords | 100 | assistant,agents,bots,chat,desktop,remote,voice,call,approve,notes,tasks,design,automation |
| Category | | Productivity. Second: Developer Tools |

**Description**

Kairos Agents is the phone side of Kairos, the assistant app that runs on your own computer.

Your chats, bots and files stay on your desktop. The phone connects to it, so you can carry on where you left off.

- Chat with the models you set up on your desktop, and see each chat's model at a glance
- Message your bots, or call them and talk
- Answer their questions and approve what they want to do, from the Lock Screen too
- See what is being worked on right now, and open it with one tap
- Read and share the documents, designs and videos they made
- Look after your notes, tasks, calendar and mail
- Three looks: warm brown, night and parchment

You need Kairos on a Mac or Windows computer. Without one, the app opens on sample data so you can look around.

## Privacy answers

These match `KairosAgents/PrivacyInfo.xcprivacy`.

- **Tracking:** no.
- **Data collected:** one kind, *Device ID*, for app functionality only, not linked to the person. It is the phone's push token, which the push relay keeps so a notification can reach the phone (`relay/README.md`).
- **Not collected:** chats, files, voice and contacts go only between the phone and the person's own desktop. A chat's title passes through the relay for a notification and is not kept; with Private on it is never sent.
- **What the desktop does:** the person's own desktop sends chats to the model company they chose there. The privacy policy has to say so, since Apple asks for it when words go to an outside AI.

## Notes for the reviewer

- With no desktop paired, every screen works on sample data. No account is needed.
- Pairing: on the desktop, Settings, Phone, then type the six digits here.
- `voip` in background modes is for bots that call; `audio` keeps a call going with the screen off.
- The microphone is used only in a call or while dictating.
- Speech recognition is used only in a call while a request waits, to hear the word that approves or declines it. It runs on the phone, and no sound leaves it for this.
- The camera is used for a photo or video to send. In a call it stays off until the person turns it on and agrees to a notice; then one still picture goes with each thing they say. A desktop has to allow it, and none does yet.

## Checked against the code, 23 December 2026

- `UserDefaults` is the only API in use that Apple asks a reason for. No file dates, start-up time, disk space or keyboard list are read.
- Encryption: `ITSAppUsesNonExemptEncryption` is false; the app uses only the system's own.
- Every permission the app asks for has its sentence in `project.yml`.

## Still needed from the owner

1. A privacy policy page and a support page on the website, and their addresses.
2. The version number to launch with (it says 0.1.0 now), the price and the countries.
3. The age rating questions: the chat can answer about anything, so the answers are a decision.
4. Screenshots chosen from the build's own pictures, 6.9 inch iPhone and 13 inch iPad.
5. A paired desktop the reviewer can reach, or word that sample data is enough.
6. From April 2027 Apple wants builds made with the iOS 27 SDK; the build machine still uses 26.
7. The submit button itself.
