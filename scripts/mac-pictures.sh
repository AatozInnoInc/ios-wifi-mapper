#!/bin/bash
# mac-pictures.sh <Glowfield.app> [screen…]: takes a picture of each screen of a Debug build on sample data, and updates
# the ones in screenshots/mac that look different. Needs a signed-in desktop. The app draws its own window
# (App/Debug/MacPageCapture.swift), so nothing else on the screen can end up in a picture.
set -euo pipefail
cd "$(dirname "$0")/.."
binary="$1/Contents/MacOS/Glowfield"
shift
screens=("$@")
if [ ${#screens[@]} -eq 0 ]; then
  screens=(projects project floor survey signal devices bluetooth wifi target find settings insights compare export welcome
           settings-spaceCow find-spaceCow insights-jade) # In the dark, a picture can't show the sidebar's glass.
fi

work=$(mktemp -d)
app=""
trap '[ -z "$app" ] || kill "$app" 2>/dev/null || true; rm -rf "$work"' EXIT
swiftc -O -o "$work/picture" scripts/picture.swift
documents="$HOME/Library/Containers/com.aatozinnovations.com.glowfield/Data/Documents"
out=screenshots/mac
mkdir -p "$out"
missed=0
for screen in "${screens[@]}"; do
  taken=""
  for attempt in 1 2 3; do
    SCREENSHOT_ROUTE=$screen TZ=UTC "$binary" > "$work/log" 2>&1 &
    app=$!
    sleep $((1 + attempt * 2))
    # A name of its own each time, so a late picture of another screen can't be taken for this one.
    name="$screen-$RANDOM"
    if [ -d "$documents" ]; then
      echo "$name" > "$documents/capture-now"
      for _ in $(seq 40); do
        if [ -f "$documents/$name.png" ] || ! kill -0 "$app" 2>/dev/null; then break; fi
        sleep 0.5
      done
    fi
    kill "$app" 2>/dev/null || true
    wait "$app" 2>/dev/null || true
    app=""
    rm -f "$documents/capture-now"
    if [ -f "$documents/$name.png" ]; then
      mv "$documents/$name.png" "$work/$screen.png"
      if ! "$work/picture" blank "$work/$screen.png"; then taken="$work/$screen.png"; break; fi
    fi
  done
  if [ -z "$taken" ]; then
    echo "::error::No picture of $screen."
    tail -5 "$work/log"
    missed=1
  elif [ -f "$out/$screen.png" ] && "$work/picture" same "$out/$screen.png" "$taken"; then
    echo "  $screen (unchanged)"
  else
    mv "$taken" "$out/$screen.png"
    echo "  $screen"
  fi
done
exit $missed
