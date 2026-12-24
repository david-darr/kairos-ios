# Screens to photograph

One file per area: `<area>.txt`. Each line is a picture name, then the launch arguments.

```
vault -kDebugView library.vault
vault-light -kDebugView library.vault -kAppearance light
```

Lines starting with `#` are skipped. The build saves each picture as `<area>-<name>.png`.

`DEVICE=iphone` (the default) uses those area lists and writes to `shots/`.
`DEVICE=ipad` uses `ipad.txt`, where each row starts with `portrait`, `landscape`,
or `narrow`, followed by the picture name and launch arguments. The screenshot scheme captures
each row in Night and Light on iPad Pro 13-inch (M5) and saves it as
`shots/ipad/<layout>-<name>-<look>.png`. The narrow rows use iPadOS Windowed Apps to
resize the live simulator window below 600 points and check that the open bot chat
keeps its draft. Build runs both devices by default.

## Which runs a change needs

GitHub has few Macs, and every run that fails sends a mail. So start only what a change can affect, and before
starting it again for newer code, cancel your own older run (`gh run cancel <id>`) unless only tests or tools changed.
A build for TestFlight still needs every group once on its own app code.

- Scrolling, the transcript, a reply being written: `testUpDown`, `testUpDownBot`, `testUpDownPages` three times each,
  the `testScrollButton…`, `testEarlierMessages`, `testFindLongChat` and `testTyping…` tests.
- The prompt bar, the popups: the `testPopup…` and `testTyping…` tests.
- Calls: `testRoomCall`, `testPill…`, `testCall…`. Bots in a chat: `testChatBot…`, `testBotChat…`, `testModel…`.
- One screen: that screen's own list in this folder, on an iPhone; the iPad too if its layout changed.
- Only tests or tools: the tests that changed. Only words in a file like this: nothing.

At most about 15 names in a run. A trial that is meant to fail, or to provoke a fault, is started with
`-f experiment=true`: it ends green and its summary lists what failed. Never use that for code that is to be merged.
