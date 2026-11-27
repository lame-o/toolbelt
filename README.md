<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Toolbelt app icon: a glass pie wheel with one glowing slice">
</p>

<h1 align="center">Toolbelt</h1>

<p align="center">
  A pie launcher, a file shelf and screenshot shortcuts in one tiny menu bar app for macOS.
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white">
  <img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue">
</p>

<p align="center">
  <a href="https://github.com/lame-o/toolbelt/releases/latest"><b>Download</b></a> ·
  <a href="#shortcuts">Shortcuts</a> ·
  <a href="#install">Install</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

<p align="center">
  <img src="docs/pie.png" width="460" alt="The Toolbelt pie: app icons around a Liquid Glass ring, with Google Chrome highlighted">
</p>

Toolbelt started as a replacement for two paid utilities that each did one thing: a pie menu for switching
apps and a drop shelf for files. It's now one native app of about 2 MB that uses no CPU when idle, has
no account and sends nothing anywhere.

- **Pie launcher.** Hold a shortcut, flick toward an app and let go.
- **File shelf.** Shake a file while you drag it and a shelf opens under the pointer.
- **Grab and paste files.** Take files from Finder with one shortcut, then attach them in Slack, Claude or Mail with another.
- **Screenshots to the clipboard.** Take a screenshot and paste it straight into a chat.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| <kbd>⌥</kbd> <kbd>`</kbd> | Open the pie (hold and flick, or tap and pick) |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>S</kbd> | Screenshot an area to the clipboard |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>A</kbd> | Screenshot an area to the clipboard and a shelf |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | Grab the files selected in Finder |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>V</kbd> | Paste the grabbed files as attachments |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>D</kbd> | Open an empty shelf |
| Shake while dragging | Open a shelf under the pointer |

Every shortcut can be changed or turned off in Settings. Everything is also in the menu bar menu.

## Pie launcher

Hold <kbd>⌥</kbd> <kbd>`</kbd>, move toward a slice and let go. A quick tap leaves the pie open instead, so
you can click a slice, press its number, or use the arrow keys and Return. <kbd>Esc</kbd> closes it.

A slice can:

| Slice | What it does |
| --- | --- |
| App | Opens it, or switches to it if it's running |
| File or folder | Opens it in its default app or in Finder |
| Website | Opens it in your browser |
| Command | Runs a shell command in zsh, like `open -a Slack && open https://calendar.google.com` |
| Text snippet | Pastes text into the app in front |
| Built-in action | Screenshot to clipboard, grab or paste files, new shelf, and more |

Up to ten slices. Add, reorder and edit them in Settings, where a live preview shows the pie as you go.

<p align="center">
  <img src="docs/settings-pie.png" width="720" alt="Pie Launcher settings with a live preview of the pie and the list of slices">
</p>

## File shelf

<p align="center">
  <img src="docs/shelf-hero.png" width="720" alt="A Liquid Glass shelf open under a glowing MacBook notch, holding a PDF, a text file and two photos">
</p>

Park files while you move between apps, then drag them out wherever they need to go.

- **Shake to open.** Wiggle a file left and right while you drag it, and a shelf opens right under the pointer.
- **Or drag toward the notch.** The shelf drops down before you reach the top edge, where macOS would open Mission Control.
- **Works like Finder.** Click to select and double-click to open. <kbd>Space</kbd> opens Quick Look, <kbd>⌘C</kbd> copies.
  Right-click for Share, Save Copies To and Compress to Zip.
- **Shelves remember.** Closed shelves stay in the menu bar under Recent Shelves.
- Files are referenced where they are, not copied.

### Grab and paste files

Select files in Finder and press <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>C</kbd>. They land on a shelf and on the clipboard.
In Slack, Claude, Mail or any upload box, press <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>V</kbd> to attach them as real files,
the same as dragging them in. Select items on the shelf first to paste only those.

## Screenshots

| Shortcut | What it does |
| --- | --- |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>S</kbd> | Select an area (or press Space for a window). It goes straight to the clipboard, so <kbd>⌘V</kbd> pastes it into any chat. |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>A</kbd> | Same, and it also opens on a shelf so you can drag it into an upload. |

Screenshots you take with the system's <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>4</kbd> are copied to the clipboard too, and still
save to your Desktop as usual. Toolbelt watches the folder with a kernel event, not a timer. The pie can also hold
Window to Clipboard and Latest Screenshot.

<p align="center">
  <img src="docs/settings-screenshots.png" width="720" alt="Screenshot settings: capture shortcuts and options for system screenshots">
</p>

## Settings

Every shortcut can be changed or turned off. Settings also shows which permissions are granted and links straight to
the right page in System Settings.

<p align="center">
  <img src="docs/settings-shelf.png" width="49%" alt="Shelf settings: shake while dragging, sensitivity, notch, and grab and paste shortcuts">
  <img src="docs/settings-general.png" width="49%" alt="General settings: open at login, permission status with Allow buttons, and About">
</p>

## Install

Needs macOS 26 Tahoe or later on Apple silicon.

1. Download `Toolbelt.zip` from the [latest release](https://github.com/lame-o/toolbelt/releases/latest) and unzip it.
2. Move `Toolbelt.app` to Applications and open it.
3. Toolbelt isn't notarized by Apple, so macOS blocks it the first time. Open System Settings > Privacy & Security,
   scroll down and click **Open Anyway**.

Toolbelt lives in the menu bar and adds itself to Login Items on first launch. You can turn that off in
Settings > General.

### Build from source

Needs Xcode or the Command Line Tools. Building takes under a minute.

```sh
git clone https://github.com/lame-o/toolbelt.git
cd toolbelt
./build.sh --install
```

That builds `Toolbelt.app`, copies it to Applications and opens it.

### Permissions

macOS asks for each one the first time you use the feature that needs it:

| Permission | Needed for |
| --- | --- |
| Screen Recording | The screenshot shortcuts |
| Accessibility | Pasting grabbed files and text snippets (Toolbelt presses <kbd>⌘V</kbd> for you) |
| Automation (Finder) | Reading which files are selected when you grab them |
| Desktop folder | Copying new system screenshots to the clipboard |

Global shortcuts use Carbon hot keys and drag detection uses mouse event monitors, so neither needs a permission.

### Keeping permissions across rebuilds

macOS ties permissions to the app's code signature. Ad-hoc signatures change on every build, so you would have to
grant them again each time. If your keychain has a code signing identity named **Local Code Signing**, `build.sh`
uses it instead and the grants stick. To create one:

```sh
cat > /tmp/cs.cnf <<'EOF'
[req]
distinguished_name=dn
prompt=no
[dn]
CN=Local Code Signing
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
EOF
openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/cs.key -out /tmp/cs.pem -days 3650 -config /tmp/cs.cnf -extensions ext
openssl pkcs12 -export -legacy -inkey /tmp/cs.key -in /tmp/cs.pem -out /tmp/cs.p12 -passout pass:x
security import /tmp/cs.p12 -k ~/Library/Keychains/login.keychain-db -P x -T /usr/bin/codesign
rm /tmp/cs.key /tmp/cs.p12
```

### Uninstall

Turn off **Open Toolbelt at login** in Settings > General, quit from the menu bar, and delete `Toolbelt.app`. To
remove its settings and saved shelves too:

```sh
defaults delete io.github.lame-o.toolbelt
rm -rf ~/Library/Application\ Support/Toolbelt
```

## How it's built

There's no Xcode project and no dependencies: `build.sh` calls `swiftc` on `Sources/Toolbelt` and assembles the bundle.

| File | What it does |
| --- | --- |
| `PieController.swift` | The pie window, pointer tracking and its SwiftUI view |
| `Pie.swift` | Slices, the saved slice list, and running a slice |
| `FileClip.swift` | Grabbing the Finder selection and pasting files |
| `Screenshots.swift` | Capture shortcuts and the screenshot-folder watcher |
| `HotKeys.swift` | Rebindable global shortcuts, with key-release events for hold-to-pick |
| `SettingsView.swift` | The Settings window |
| `ShakeDetector.swift`, `Shelf*.swift`, `ItemViews.swift` | The shelf |

Event monitors and timers only run while they're needed (while the pie is open, or while the mouse button is held
down), so Toolbelt sits at 0% CPU the rest of the time.

`scripts/snapshots.sh` retakes the screenshots in `docs/`, and `scripts/make_icon.swift` draws the app icon.

## Credits

The shelf is [Ledge](https://github.com/Jamesborlands/ledge) by James Borland, used under the MIT license.
The shelf screenshots above come from Ledge's README.

## License

MIT. See [LICENSE](LICENSE).
