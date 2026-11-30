#!/usr/bin/env bash
# Refreshes Formwise's prediction logic (Model.lua, Player.lua) from an updated Formwise download.
# Usage: ./sync.sh [path/to/Formwise]   (default: ../Formwise next to this folder)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="${1:-$here/../Formwise}"
for f in Model.lua Player.lua; do
    if [ ! -f "$src/$f" ]; then echo "missing $src/$f" >&2; exit 1; fi
    if cmp -s "$src/$f" "$here/Formwise/$f"; then
        echo "$f: unchanged"
    else
        diff -u "$here/Formwise/$f" "$src/$f" || true
        cp "$src/$f" "$here/Formwise/$f"
        echo "$f: updated"
    fi
done
[ -f "$src/LICENSE" ] && cp "$src/LICENSE" "$here/LICENSE-Formwise.txt"
echo "Done. Formwise's Core.lua may also have changed; Tracker.lua is lifted from it by hand."
