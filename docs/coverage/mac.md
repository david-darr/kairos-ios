# Mac coverage

The Mac app is the iPad app under Mac Catalyst, plus `KairosMacKit`, a small AppKit bundle loaded into the same
process. Plan: the Mac plan, unit M1 (`area/mac-shell`). Later units (release, the four sources) add their rows here.

## M1: the Mac shell

- **Catalyst build.** `SUPPORTS_MACCATALYST` on the app target only (`project.yml`, `project-widgets.yml`). Compile builds it with `platform=macOS,variant=Mac Catalyst`, unsigned.
- **Widgets left out.** The widget extension's dependency has `platformFilter: iOS`; the Mac app has no extension.
- **Layout.** iPad idiom, scaled (`TARGETED_DEVICE_FAMILY "1,2"`, no Mac idiom). `Device.isMac` is true and `Device.isPad` stays true, so the wide layout (`RegularShell`) runs; copy says "this Mac", and the look setting reads "Match Mac".
- **Mac bundle id.** `app.kairos-agents.mac` through `PRODUCT_BUNDLE_IDENTIFIER[sdk=macosx*]` and `DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER = NO`. The iPhone and iPad id is unchanged (`app.kairos-agents.mobile`). Compile prints the Mac app's id.
- **Entitlements.** `KairosMac/Support/KairosMac.entitlements`, Mac builds only: no sandbox, Apple Events, camera, microphone, Photos, Contacts, push (`com.apple.developer.aps-environment`), time-sensitive notifications. Hardened runtime on for Mac builds. Not applied yet: CI builds are unsigned (unit M2 signs).
- **Info.plist strings.** `NSAppleEventsUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSContactsUsageDescription`, for the sources in later units.
- **CallKit, PushKit, Live Activities.** Guarded with `targetEnvironment(macCatalyst)`: no CallKit provider or PushKit registry (`CallCenter.start`, `usesCallKit`), `LiveActivities` is a stub that does nothing, and the `ActivityAttributes` conformance is iPhone and iPad only.
- **Ring on a Mac.** A `ring` push becomes a time-sensitive notification (`Mac/MacRing.swift`, category `kairos.ring`) with Answer and Decline. Answer, or a click, follows the ring link to `CallCenter.answerFromLink`, which opens the app's own call screen; Decline tells the desktop no; a `bot_call_end` push or the ring running out removes it. It shows even with Kairos in front. Compiled only: no push reaches a CI runner, and the relay sends rings as VoIP today (unit M2 adds the Mac topic).
- **Haptics.** Do nothing on a Mac (`Haptics`).
- **KairosMacKit.** A macOS bundle target embedded only in the Mac build (`Contents/PlugIns/KairosMacKit.bundle`, `platformFilter: macOS`), loaded once at launch (`Mac/MacKit.swift`) and reached only through `MacPowers` (`KairosMac/Shared/MacPowers.swift`). Compile checks it is in the Mac app and not in the iPhone and iPad app, launches the app, and needs "MacKit loaded".
- **Menu-bar item.** Kip's silhouette as a template image; Open Kairos, the four sources (Messages, Photos, iCloud Drive, iPhone) shown as Off, Quit Kairos. Not pictured: the runner capture is of the window only.
- **Open at login.** `SMAppService.mainApp`, off by default, a switch in You, This Mac (`Mac/MacSettings.swift`). If macOS needs approval, the row says where. If the bundle did not load, the switch is off and says why. The register call itself is not exercised in CI (it changes the runner's login items).
- **Closing the window keeps Kairos running.** The close button and Command-W hide the window instead (`KeepInMenuBar`); Open Kairos, the Dock icon or reopening the app brings it back. Compile's close check closes the window, sees it hidden with the app still running, and sees it come back with Open Kairos.
- **Window.** One window (no multiple scenes), title bar hidden, the sidebar runs to the top with the traffic lights over it (`MacSidebarTop`), minimum 900 by 600 Mac points (`Mac/MacWindow.swift`).
- **Menus.** From `Shell/ShellCommands.swift`, unchanged: New Chat, Home, Make, Library, Desktop, Search, You and Settings, Back, Refresh, Stop or Close.
- **Pictures.** `Build` with `device=mac` pictures the window at 1280 by 800 points in Night and Light (`Tools/mac/screens.txt`: home, chat, bot chat, make, library, desktop, you), captured on the runner with `screencapture -l`.

Proof runs: Compile 48316791733 (bundle loaded, smoke and close check), Mac pictures 48321308856 (14 pictures at 1280
by 800), iPhone and iPad before and after 48312876470 / 48323644357 and 48312880298 / 48323650700.
