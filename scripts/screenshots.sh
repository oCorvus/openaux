#!/bin/bash
# Regenerates the README screenshots (docs/images/panel-{light,dark}[-collapsed].png), and one per
# language for the translated manuals (panel-light-<language>.png), from a demo build:
# the real menu UI filled with sample devices and apps, on a plain backdrop. Demo mode is compiled
# only into this build (own bundle ID), so release builds never include it. Touches no audio.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh --demo >/dev/null
NAME="$(plutil -extract CFBundleExecutable raw Resources/Info.plist)"
APP="$PWD/build/demo/$NAME.app"
mkdir -p docs/images
pid=""
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null || true' EXIT  # never leave a demo window behind

shots=(light dark light-collapsed dark-collapsed)
for dir in Resources/*.lproj; do
  lang="$(basename "$dir" .lproj)"
  [ "$lang" = en ] || shots+=("light-$lang")
done
# Or only the ones you name, e.g. scripts/screenshots.sh light-de. "check-de" opens every section and
# saves to build/check/ instead, to see that a translation fits; "stuck" previews the inline Reset Audio button.
[ $# -gt 0 ] && shots=("$@")

front_pid() { lsappinfo info -only pid "$(lsappinfo front)" 2>/dev/null | sed 's/[^0-9]//g'; }

for shot in "${shots[@]}"; do
  lang=en
  case "$shot" in light|dark|*-collapsed|stuck) ;; light-*|check-*) lang="${shot#*-}" ;; esac
  out="docs/images/panel-$shot.png"
  args=(--demo -AppleLanguages "($lang)")
  case "$shot" in light*) args+=(--light) ;; esac
  case "$shot" in *collapsed) args+=(--collapsed) ;; esac
  case "$shot" in stuck) mkdir -p build/check; out="build/check/stuck.png"; args+=(--light --collapsed --stuck) ;; esac
  case "$shot" in check-*) mkdir -p build/check; out="build/check/$lang.png"
    args+=(--light --expanded -outputPriority "(demo.90002, demo.90005)") ;; esac
  ok=""
  for _try in 1 2 3; do  # again if another app took the focus (it would draw grey sliders)
    open -n "$APP" --args "${args[@]}"
    pid=""; wid=""
    for _ in $(seq 1 40); do  # wait up to 10 s for the window
      sleep 0.25
      pid="$(pgrep -nf "$APP/Contents/MacOS/$NAME" || true)"
      [ -n "$pid" ] && wid="$(swift scripts/window-id.swift "$pid" 2>/dev/null || true)"
      [ -n "$wid" ] && break
    done
    [ -n "$wid" ] || { echo "demo window didn't appear"; exit 1; }
    # Wait until the demo is the frontmost app (unfocused windows draw grey switches and sliders).
    for _ in $(seq 1 20); do
      front="$(front_pid)"
      [ "$front" = "$pid" ] && break
      sleep 0.25
    done
    sleep 1  # let it settle
    screencapture -o -l "$wid" "$out"
    front="$(front_pid)"; shot_pid="$pid"
    kill "$pid" 2>/dev/null || true; pid=""
    # The demo window is 400 points wide (the menu's 320 plus margins); any other width means it was caught mid-animation or in Stage Manager.
    width="$(sips -g pixelWidth "$out" | awk '/pixelWidth/ {print $2}')"
    [ "$front" = "$shot_pid" ] && [ $((width % 400)) = 0 ] && { ok=1; break; }
  done
  [ -n "$ok" ] || { echo "$out: the demo kept losing focus or changing size"; exit 1; }
  echo "$out"
done
