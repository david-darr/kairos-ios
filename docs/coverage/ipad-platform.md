# iPad platform coverage

- Universal device support comes from `project.yml` and `project-widgets.yml`. Both app configurations support all four iPad orientations and portrait on iPhone. The embedded widget also supports both families.
- iPad window resizing and side-by-side multitasking are enabled by the app's orientation list and `UIRequiresFullScreen: false` in both specs.
- Build captures regular-width portrait and landscape in Night and Light using `Tools/screens/ipad.txt`. The manifest also lists the manual narrow-window check for the shell's compact fallback.
- Wide windows (regular width) use `Shell/RegularShell.swift`: a floating glass sidebar (icons only when the window is under 1100 pt wide, or by the toggle beside You), the chat list column on Home, and the open page in the detail column. One ground and one glow cover the whole window. Home with nothing open shows tiles and cards. The gold action button and the Search field sit at the top of the sidebar; live work is a row at the foot of the sidebar; toasts float at the bottom of the detail column. All bots opens in the detail column. Chats, settings pages and the Vault reader keep a readable column width.
- Wide Library (`Features/Library/LibraryRegular.swift`): Mail and Calendar are list and detail (the message and the event open in a pane beside the list); Files is two columns; the Vault shows its folder tree beside the open note.
- Wide You: the settings list on the left, the chosen page on the right (not a sheet).
- Compact width on iPhone is untouched: `ShellView.phoneShell`. A narrow iPad window uses the same layout; the system's window controls still sit over its top left corner (open).
- Keyboard: `Shell/ShellCommands.swift` declares the menu-bar commands once (Cmd-N, Cmd-K, Cmd-1 to 4, Cmd-comma, Cmd-[, Cmd-R, Esc); Cmd-Return sends from either composer; Esc stops a running reply, else closes the top sheet or page.
- Pointer: every `PressStyle` button gets the system hover highlight. Long-press menus answer a right-click.
- Drag and drop: files and pictures dropped on a chat go through `ChatMediaPickers.drop`, the same attachment rules as the pickers.
