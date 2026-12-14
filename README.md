<p align="center">
  <img src="docs/icon-pocket.png" width="128" height="128" alt="Toolbelt’s orange pocket holding a cursor and a blue folder">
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
- **Search.** One box for apps, files, System Settings, Toolbelt actions, snippets and sums, like Spotlight.
- **File shelf.** Shake a file while you drag it and a shelf opens under the pointer.
- **Grab and paste files.** Take files from Finder with one shortcut, then attach them in Slack, Claude or Mail with another.
- **Screenshots to the clipboard.** Take a screenshot and paste it straight into a chat.
- **Clipboard history.** Search everything you copied and paste it again.
- **Snippets.** Save text you reuse, then paste it from a search or by typing a keyword.
- **File browser.** Your downloads and saved files sorted by type with a live preview, without moving any of them.
- **Local ports and agent sessions.** See the dev servers and the Claude Code, Codex and Antigravity sessions running on your Mac, jump to one, or kill it.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| <kbd>⌥</kbd> <kbd>`</kbd> | Open the pie (hold and flick, or tap and pick) |
| <kbd>⌥</kbd> <kbd>Space</kbd> | Search apps, files, settings and more |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>S</kbd> | Screenshot an area to the clipboard |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>A</kbd> | Screenshot an area to the clipboard and a shelf |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | Grab the files selected in Finder |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>V</kbd> | Paste the grabbed files as attachments |
| <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>D</kbd> | Open an empty shelf |
| <kbd>⌥</kbd> <kbd>V</kbd> | Open the clipboard history |
| <kbd>⌥</kbd> <kbd>S</kbd> | Search snippets |
| <kbd>⌥</kbd> <kbd>F</kbd> | Browse files |
| <kbd>⌥</kbd> <kbd>P</kbd> | Show local ports |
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

## Search

Press <kbd>⌥</kbd> <kbd>Space</kbd> and start typing. One box finds:

| Source | What you get |
| --- | --- |
| Apps | Everything in your Applications folders, matched the way you'd type it: `chr` for Chrome, `vsc` for Visual Studio Code |
| Files | Files and folders in your home folder and iCloud Drive, by name or by the words inside them, from the Spotlight index macOS already keeps |
| System Settings | Panes like Wi-Fi, Displays or Privacy & Security, also by what's in them (`dark mode`, `vpn`) |
| Toolbelt | Its own actions, such as Screenshot to Clipboard or Clipboard History |
| Snippets | Paste one by name |
| Sums | `18% * 240` shows 43.2, and Return copies it |

Return opens the top result, <kbd>⌘</kbd> <kbd>↩</kbd> shows a file in Finder and <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>C</kbd> copies its path.
The search learns what you pick, so what you usually open for `ch` comes first next time. To use <kbd>⌘</kbd> <kbd>Space</kbd>,
turn off Spotlight's shortcut in System Settings › Keyboard › Keyboard Shortcuts › Spotlight, then set it in Toolbelt's Settings.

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

## Clipboard history

Press <kbd>⌥</kbd> <kbd>V</kbd> to see what you've copied: text, links, colors, images and files, newest first,
with a preview and where each one came from. Type to search, or press <kbd>Tab</kbd> to show one type.
Toolbelt reads the text in copied images on your Mac, so a screenshot turns up when you search for words in it.

| Key | What it does |
| --- | --- |
| <kbd>↩</kbd> | Paste into the app in front |
| <kbd>⌘</kbd> <kbd>↩</kbd> | Copy without pasting |
| <kbd>⇧</kbd> <kbd>↩</kbd> | Paste as plain text |
| <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>P</kbd> | Pin or unpin (pinned entries stay at the top and never expire) |
| <kbd>⌃</kbd> <kbd>X</kbd> | Delete the entry |

The history stays on your Mac, in `~/Library/Application Support/Toolbelt/Clipboard`. Entries are kept for 30 days
unless you change that in Settings, where you can also clear the history or turn it off. Anything a password manager
marks as private is never saved. macOS has no clipboard notification, so Toolbelt compares the clipboard's change
count twice a second, which doesn't register as CPU use.

## Snippets

Save text you type again and again in Settings > Snippets: a name, the text and an optional keyword.

- **Type the keyword** in any app (say `;sig`) and it's replaced with the snippet. Start keywords with a symbol so
  they never fire in the middle of a normal word. One keyword can't start with another.
- **Or press <kbd>⌥</kbd> <kbd>S</kbd>** to search your snippets. <kbd>↩</kbd> pastes into the app in front,
  <kbd>⌘</kbd> <kbd>↩</kbd> copies, <kbd>⌘</kbd> <kbd>N</kbd> makes a new one, <kbd>⌘</kbd> <kbd>E</kbd> edits and
  <kbd>⌃</kbd> <kbd>X</kbd> deletes.

Snippets can hold placeholders that are filled in when they're pasted:

| Placeholder | Becomes |
| --- | --- |
| `{clipboard}` | What's on the clipboard |
| `{date}`, `{time}`, `{datetime}`, `{day}` | Today's date, the time, both, or the weekday |
| `{uuid}` | A new UUID |
| `{cursor}` | Where the cursor ends up after pasting |

Pasting a snippet leaves your clipboard as it was. Keyword expansion needs the Accessibility permission, because
macOS only shows other apps' typing to apps that have it. Toolbelt listens only while a snippet has a keyword, keeps
just the last few characters in memory and writes none of it down.

## File browser

Press <kbd>⌥</kbd> <kbd>F</kbd> for a tidy view of your Downloads and Desktop: newest first, searchable, and filtered to
one file type with <kbd>Tab</kbd>. Toolbelt only reads the folders. Nothing is moved or renamed, so a file's path is
the same the moment it lands as it is a month later. Add or remove folders in Settings > Files.

The right side is the preview Finder shows for Space (PDFs, images, video, documents, text), and it's there as you
arrow through the list.

| Key | What it does |
| --- | --- |
| <kbd>Space</kbd> | Open the preview up to fill the window, and back |
| <kbd>←</kbd> <kbd>→</kbd> | Move through an HTML slide deck while its preview is opened up |
| <kbd>↩</kbd> | Paste the file into the app in front, as an attachment |
| <kbd>⌘</kbd> <kbd>↩</kbd> | Copy the file |
| <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | Copy its path |
| <kbd>⌘</kbd> <kbd>O</kbd> | Open it |
| <kbd>⌘</kbd> <kbd>R</kbd> | Show it in Finder |

You can also drag a file out of the list. HTML files are drawn as a still page until you press Space: only then do
their scripts run and can they load anything from the network, since most of what sits in Downloads came from the
internet. Toolbelt reads the text in pictures here too, so searching finds a screenshot by the words in it.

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
| Accessibility | Pasting grabbed files, snippets and clipboard history entries (Toolbelt presses <kbd>⌘V</kbd> for you), and expanding snippet keywords |
| Automation (Finder) | Reading which files are selected when you grab them |
| Desktop folder | Copying new system screenshots to the clipboard, and the file browser |
| Downloads folder | The file browser |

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

## Local ports

Press <kbd>⌥</kbd> <kbd>P</kbd> to see what's listening on this Mac: each dev server's port, what it is (`vite`,
`http.server`, `postgres`), the folder it was started in, the command line, when it started and where it runs
(say, "Claude Code in Ghostty"). The list refreshes while it's open, and you can search it by port, name or folder.

| Key | What it does |
| --- | --- |
| <kbd>↩</kbd> | Opens `http://localhost:<port>` in your browser |
| <kbd>⌘</kbd> <kbd>↩</kbd> | Shows the terminal or app the server runs in |
| <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | Copies the address |
| <kbd>⌘</kbd> <kbd>R</kbd> | Shows its folder in Finder |
| <kbd>⌃</kbd> <kbd>X</kbd> | Kills it: asks it to quit, then forces it if it hasn't after a moment |
| <kbd>⇥</kbd> | Switches between dev servers, every port and agent sessions |

Dev servers are ports below 49152; the rest (helper ports that apps and agent sessions open at random) are under
All Ports. macOS's own services, such as AirDrop and Handoff, are never listed: they're always there and killing one
only breaks a feature until macOS starts it again. A server that other devices on your network can reach is flagged. In Terminal and iTerm,
showing a server selects its exact tab (macOS asks once before Toolbelt can control them); other apps are brought
to the front. Programs run by other users aren't listed.

When killing something does more than it looks like, the window says so before you do it and asks for a second
press: the port belongs to an agent session or an app, the same process serves other ports, a session is
in the middle of working, or quitting a desktop app takes every thread with it.

### Agent sessions

Press <kbd>⇥</kbd> twice in the window (or pick Agent Sessions from the menu bar menu or Search) to list the coding
agents that are running: every Claude Code, Codex and Antigravity session in a terminal, plus the Codex and
Antigravity desktop apps. Each shows its name, whether it's busy, the app it runs in, its folder and git branch,
the dev servers it started, and when it started and was last active. Busy sessions come first.

| Key | What it does |
| --- | --- |
| <kbd>↩</kbd> | Goes to the terminal or app the session runs in |
| <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | Copies the command that resumes a Claude Code session |
| <kbd>⌘</kbd> <kbd>R</kbd> | Shows its folder in Finder |
| <kbd>⌃</kbd> <kbd>X</kbd> | Kills a terminal session, or quits a desktop app |

Names and busy/idle come from the record Claude Code keeps of each live session; Codex and Antigravity sessions in a
terminal are named after their folder. A desktop app keeps its threads inside itself, so it gets one row: the
Codex app's is named after the thread used last and lists the recent ones.

## How it's built

There's no Xcode project and no dependencies: `build.sh` calls `swiftc` on `Sources/Toolbelt` and assembles the bundle.

| File | What it does |
| --- | --- |
| `PieController.swift` | The pie window, pointer tracking and its SwiftUI view |
| `Pie.swift` | Slices, the saved slice list, and running a slice |
| `FileClip.swift` | Grabbing the Finder selection and pasting files |
| `Screenshots.swift` | Capture shortcuts and the screenshot-folder watcher |
| `ClipboardHistory.swift`, `ClipboardPanel.swift` | The clipboard history: watcher, saved entries and the window |
| `Snippets.swift`, `SnippetPanel.swift` | Snippets: the saved list, placeholders, keyword expansion and the search window |
| `FilesPanel.swift` | The file browser: folder scan, the window and its previews |
| `PortsPanel.swift`, `AgentSessions.swift` | Local ports and agent sessions: the scans, the window, and showing or killing a server or session |
| `HotKeys.swift` | Rebindable global shortcuts, with key-release events for hold-to-pick |
| `SettingsView.swift` | The Settings window |
| `ShakeDetector.swift`, `Shelf*.swift`, `ItemViews.swift` | The shelf |

Event monitors and timers only run while they're needed (while the pie is open, or while the mouse button is held
down), so Toolbelt sits at 0% CPU the rest of the time. The one exception is the clipboard history's change-count check.

`scripts/snapshots.sh` retakes the screenshots in `docs/`. If `Resources/AppIcon-Pocket.icns` is missing,
`build.sh` recreates it from `docs/icon-pocket.png`.

## Credits

The shelf is [Ledge](https://github.com/Jamesborlands/ledge) by James Borland, used under the MIT license.
The shelf screenshots above come from Ledge's README.

## License

MIT. See [LICENSE](LICENSE).
