# iPad platform coverage

- Universal device support comes from `project.yml` and `project-widgets.yml`. Both app configurations support all four iPad orientations and portrait on iPhone. The embedded widget also supports both families.
- iPad window resizing and side-by-side multitasking are enabled by the app's orientation list and `UIRequiresFullScreen: false` in both specs.
- Build captures regular-width portrait and landscape in Night and Light using `Tools/screens/ipad.txt`. The manifest also lists the manual narrow-window check for the shell's compact fallback.
- Wide windows (regular width) use `Shell/RegularShell.swift`: a floating glass sidebar (icons only when the window is under 1100 pt wide, or by the Collapse row), the chat list column on Home, and the open page in the detail column. Home with nothing open shows cards in a grid. The gold action button sits at the top of the sidebar. The live-work pill and toasts float at the bottom of the detail column. Compact width (iPhone, narrow split view) is untouched: `ShellView.phoneShell`.
- Keyboard: `Shell/ShellCommands.swift` declares the menu-bar commands once (Cmd-N, Cmd-K, Cmd-1 to 4, Cmd-comma, Cmd-[, Cmd-R, Esc); Cmd-Return sends from either composer; Esc stops a running reply, else closes the top sheet or page.
- Pointer: every `PressStyle` button gets the system hover highlight. Long-press menus answer a right-click.
- Drag and drop: files and pictures dropped on a chat go through `ChatMediaPickers.drop`, the same attachment rules as the pickers.
