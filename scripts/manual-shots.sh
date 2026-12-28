#!/bin/bash
# Makes the manual's pictures, docs/manual/img/<language>/*.jpg, from a demo build with sample devices and apps.
# The demo stays behind your windows, except for the pictures of an open menu: those fill the screen for a few seconds, so that
# nothing real shows through the menu.
# Usage: scripts/manual-shots.sh [language...], English without one. "--keep" also keeps the whole captures in build/check/manual/.
set -euo pipefail
cd "$(dirname "$0")/.."
KEEP=""; [ "${1:-}" = --keep ] && { KEEP=1; shift; }
scripts/build-app.sh --demo >/dev/null 2>&1
APP="$PWD/build/demo/$(plutil -extract CFBundleExecutable raw Resources/Info.plist).app"
WALLPAPER="${WALLPAPER_LIGHT:-$(find /System/Library/ExtensionKit/Extensions/*Wallpaper*.appex "/System/Library/Desktop Pictures" "$HOME/Library/Application Support/com.apple.mobileAssetDesktop" \
  -iname "*Tahoe*Light*.heic" -not -path "*/.thumbnails/*" 2>/dev/null | head -1 || true)}"
RAW="$PWD/build/check/manual"; mkdir -p "$RAW" build/check/tools
for tool in window-id menu-frames; do swiftc -suppress-warnings "scripts/$tool.swift" -o "build/check/tools/$tool"; done
pid=""; trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null || true' EXIT

# capture <name> <height for a shot with an open menu, or 0> <demo options...>
capture() {
  local name="$1" menu="$2" out="$RAW/$lang-$1.png" wid h w y x; shift 2
  for _try in 1 2 3; do
    rm -f "$out"
    open -g -n "$APP" --args --demo --light --background -AppleLanguages "($lang)" "$@"
    pid=""; wid=""
    for _ in $(seq 40); do
      sleep 0.25
      pid="$(pgrep -nf "$APP/Contents/MacOS/" || true)"
      [ -n "$pid" ] && wid="$(build/check/tools/window-id "$pid" 2>/dev/null || true)"
      [ -n "$wid" ] && break
    done
    [ -n "$wid" ] || { echo "$name: the demo window didn't appear"; exit 1; }
    sleep 1.5
    if [ "$menu" = 0 ]; then screencapture -x -o -l "$wid" "$out"
    elif read -r wid h w y x < <(build/check/tools/menu-frames "$pid" "$menu"); then
      screencapture -x -o -l "$wid" "$out"
      sips -c $((h * 2)) $((w * 2)) --cropOffset $((y * 2)) $((x * 2)) "$out" >/dev/null
    fi
    kill "$pid" 2>/dev/null || true; pid=""
    [ -s "$out" ] && return
  done
  echo "$name: no picture after three tries"; exit 1
}

# crop <picture> <capture> [left top width height, in points]: the whole capture without the numbers
crop() {
  # One pixel in, because sips centres the crop at offset 0 0.
  local out="docs/manual/img/$lang/$1.jpg" from="$RAW/$lang-$2.png" tmp="$RAW/$lang-crop.png"
  cp "$from" "$tmp"
  [ $# -gt 2 ] && sips -c $(($6 * 2)) $(($5 * 2)) --cropOffset $(($4 * 2 + 1)) $(($3 * 2 + 1)) "$tmp" >/dev/null
  sips -s format jpeg -s formatOptions 75 "$tmp" --out "$out" >/dev/null; rm "$tmp"
}

for lang in "${@:-en}"; do
  mkdir -p "docs/manual/img/$lang"
  # Where the text makes something wider or taller than in English.
  pop=590 mic=76 crossfeed=500 eq=418 advanced=593
  case $lang in
    de) pop=622 crossfeed=513 eq=444 advanced=621 ;;
    es) mic=90 crossfeed=496 eq=423 advanced=621 ;;
    fr) crossfeed=508 eq=441 advanced=639 ;;
    ja) crossfeed=542 eq=468 ;;
    pt-BR) mic=90 crossfeed=508 eq=423 advanced=621 ;;
    zh-Hans) eq=413 ;;
  esac
  capture menu 0 -wallpaper "$WALLPAPER"
  capture collapsed 0 --collapsed -wallpaper "$WALLPAPER"
  capture plain 0 --pinned
  capture effects 0 --effects --crossfeed --effects-open
  capture connecting 0 --connecting
  capture mic 0 --expanded
  capture zero 0 -sideVolume 0
  capture boost 0 --boost
  capture rate 880 --pinned -click 335,172
  capture output 560 --apps-only -click 349,251
  # The arrows in the capsules for crossfeed and EQ, under the output in use.
  capture crossfeed 480 --effects --crossfeed --effects-open -click 348,170
  capture eq 480 --effects --crossfeed --effects-open -click 348,198
  for tab in general devices advanced about; do
    extra=(); [ $tab = advanced ] && extra=(--effects --crossfeed); [ $tab = about ] && extra=(--notes)
    capture "settings-$tab" 0 --settings $tab --pinned -outputPriority "(demo.90002, demo.90003, demo.90007, demo.90001)" ${extra[@]+"${extra[@]}"}
  done

  # The panel is 320 points wide and starts 60 in; its rows are 32 high.
  crop menu menu
  crop menu-collapsed collapsed
  crop device plain          70 124 300  32
  crop disconnected plain    70 348 300  32
  crop connecting connecting 70 348 300  32
  crop rate rate             60 124 366 222
  crop keep-mic mic          70 528 300  $mic
  crop apps plain            70 612 300 162
  crop output output         60 176 $pop 360
  crop side plain            70 777 300  44
  crop side-zero zero        70 713 300  44
  crop sync plain            70 612 300  30
  crop daw plain             70 642 300  30
  crop boost boost           70 578 300 134
  # These three start at the panel's edge, because the arrow is in its margin.
  crop buttons effects       60 120 306  96
  crop crossfeed crossfeed   60 120 $crossfeed 226
  crop eq eq                 60 120 $eq 226
  crop settings-general settings-general
  crop settings-devices settings-devices
  # Down to the end of the crossfeed part; the EQ profiles are further down.
  crop settings-advanced settings-advanced 0 0 439 $advanced
  crop settings-about settings-about       0 0 439 572
  du -ch "docs/manual/img/$lang"/*.jpg | tail -1
done
[ -n "$KEEP" ] || rm -rf "$RAW"
