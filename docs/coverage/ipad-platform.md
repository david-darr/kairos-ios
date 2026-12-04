# iPad platform coverage

- Universal device support comes from `project.yml` and `project-widgets.yml`. Both app configurations support all four iPad orientations and portrait on iPhone. The embedded widget also supports both families.
- iPad window resizing and side-by-side multitasking are enabled by the app's orientation list and `UIRequiresFullScreen: false` in both specs.
- Build captures regular-width portrait and landscape in Night and Light using `Tools/screens/ipad.txt`. The manifest also lists the manual narrow-window check for the shell's compact fallback.
