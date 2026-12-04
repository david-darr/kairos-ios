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
