# Changes in the aognio Ghostty fork

This branch adds **Local Selection Mode** on macOS so text can be selected and copied from mouse-aware terminal apps such as OpenCode, even over SSH.

## Local Selection Mode

- **Edit → Local Selection Mode** toggles the mode and shows whether it is active for the current tab. The default shortcut is **⌘⇧M**.
- When enabled, dragging selects terminal text locally instead of sending the drag to the running application. Wheel events keep their normal behavior, so apps that handle scrolling still receive them. Toggling the mode does not restart or disconnect the terminal process. Turning it off restores normal mouse handling.
- The setting belongs to the tab and applies to all its split panes. New tabs start with it off. Existing tabs retain the setting when Ghostty restores their window state.
- **⌘C** copies Ghostty’s selection to the local macOS clipboard. If the remote app drew its own highlight, reselect the text with Local Selection Mode on before copying.

The shortcut can be changed through the normal `keybind` setting, for example:

```ini
keybind = cmd+shift+y=toggle_local_selection_mode
```

## OSC 52 clipboard writes

Ghostty already accepted OSC 52 clipboard requests. This branch publishes valid UTF-8 clipboard text as native macOS strings and drops denied OSC 52 write payloads before handing them to the app. Remote applications can write to the Mac clipboard over the terminal connection without X11 forwarding or a remote clipboard utility. The `clipboard-write` policies (`allow`, `ask`, and `deny`) and clipboard read policy are unchanged.

## Verification

- Automated macOS tests cover shortcut handling, per-tab isolation, mouse capture, wheel forwarding, copying a URL and code with ⌘C, state restoration, and OSC 52 write policy.
- A loopback SSH smoke test launched OpenCode and confirmed that it requested mouse capture. A separate OSC 52 payload on that SSH connection reached the local macOS clipboard.
- The Debug app was built and verified as an Apple Silicon (`arm64`) executable.
