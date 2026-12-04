# Top blur coverage

One line per feature: where it lives, or why it is not there.

- Blurred header on every screen that draws `HeaderFade` (26 screens and the four tab roots through `TabHeader`): `Design/Components.swift`, `HeaderFade`.
- Blur then ground wash, drawn once per header: a masked system material (full to the header's lower edge, clear 28 pt below) under the screen's ground and glow (60 percent at the top, 25 percent at the lower edge, clear at the end of the tail).
- At the top of a screen it reads as plain ground: the wash uses the screen's own glow position.
- No `UIScreen.main`: the window size is read once in `App/KairosAgentsApp.swift` (`RootView`) and passed down as `windowSize`.
- Reduce Transparency or Increase Contrast: the old solid header, unchanged. Reduce Motion: nothing animates here.
- Hit testing stays off for the layer.
- Check M-6 (`Chat/ChatMediaDebug.swift`) rewritten for the new geometry; shows on the Chat media checks pages.
- Pictures: `Tools/screens/top-blur.txt`, opened already scrolled with the debug argument `-kScrollY`; `-kReduceTransparency YES` forces the solid path.
- Added tab (sample web page): the page sits below the header, so nothing scrolls under it today; the blur only touches the short tail.
