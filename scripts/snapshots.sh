#!/bin/zsh
# Retakes the README screenshots in docs/ from the live app. Toolbelt covers the screen with a plain backdrop
# (--stage), opens the pie or a Settings tab, captures it with ScreenCaptureKit (--shot) and quits.
# Toolbelt needs Screen Recording; your terminal doesn't. The pie shows your own saved slices.
#
# System dialogs can still appear above the backdrop, so close anything private before running it.
#
#   ./build.sh && scripts/snapshots.sh
set -euo pipefail
cd "${0:A:h}/.."
[[ -d build/Toolbelt.app ]] || { echo "Run ./build.sh first"; exit 1; }

shoot() {
  local out=$1; shift
  # `open` (not the binary directly) so the menu bar icon isn't filed under the terminal app.
  open -n -W build/Toolbelt.app --args --stage --appearance dark "$@" --shot "$PWD/docs/$out"
  echo "Wrote docs/$out"
}

shoot pie.png --pie 1
for tab in pie shelf screenshots general; do
  shoot settings-$tab.png --settings --settings-tab $tab
done
