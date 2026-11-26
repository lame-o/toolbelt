# Toolbelt

A tiny menu bar app that replaces Dropover and Pieoneer: a file shelf, a pie launcher, and screenshot helpers.

## Pie launcher

Hold **⌥`**, move toward a slice and let go. Or tap it, then click a slice, press its number (1–9, 0),
or use the arrow keys and Return. Esc or clicking elsewhere closes it.

Slices can be apps (opens or switches), files and folders, websites, shell commands (run in zsh),
text snippets (pasted if Toolbelt has Accessibility access, else just copied), or built-in actions.
Edit them in Settings > Pie (menu bar icon > Edit Pie…). Up to 10.

## Shelf

The shelf is [Ledge](https://github.com/Jamesborlands/ledge) by James Borland (MIT): drag a file up to the notch,
**⌥⇧D** for an empty shelf, or shake a file while dragging it to open a shelf under the pointer.

## Grab and paste files

- **⌥⇧C** with files selected in Finder: they go on a shelf and the clipboard (as files, like Finder's Copy).
- **⌥⇧V** in Slack, Claude, Mail, etc.: attaches them, as if you'd dragged them out of the shelf.
  Selected shelf items only, if any are selected. Needs Accessibility (asked on first use).

## Screenshots

- **⌥⇧S** select an area; it lands on the clipboard so ⌘V pastes it into Claude or any chat.
- **⌥⇧A** same, and it also opens on a shelf so you can drag it somewhere.
- Screenshots taken with the system's ⌘⇧3/4/5 are copied to the clipboard too (Settings > Screenshots).
- Menu bar > Latest Screenshot copies your newest one and puts it on a shelf.

All shortcuts can be changed in Settings.

## Build

```sh
./build.sh            # builds build/Toolbelt.app
./build.sh --install  # installs to /Applications and relaunches
```

It signs with a "Local Code Signing" keychain identity if one exists, so macOS keeps permission grants
(Desktop folder, Screen Recording, Accessibility) across rebuilds. Without one it signs ad hoc.

Test flags: `--pie [n]` opens the pie with slice n highlighted, `--pie-snapshot out.png` renders it to a file,
`--settings-pie` opens the pie settings.
