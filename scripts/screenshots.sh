#!/bin/bash
# Regenerates the README screenshots (docs/images/*.jpg) from a demo build (the manuals' are made by manual-shots.sh):
# the real menu UI filled with sample devices and apps, under a sample menu bar on the macOS Tahoe wallpaper
# (WALLPAPER_LIGHT and WALLPAPER_DARK override the files; without one it's a plain backdrop). A plain backdrop hides your whole screen meanwhile (see shots.sh). Demo mode is compiled
# only into this build (own bundle ID), so release builds never include it. Touches no audio.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build-app.sh --demo >/dev/null
NAME="$(plutil -extract CFBundleExecutable raw Resources/Info.plist)"
APP="$PWD/build/demo/$NAME.app"
mkdir -p docs/images
. scripts/shots.sh

shots=(light dark light-collapsed dark-collapsed settings-devices feature-apps feature-eq feature-output feature-levels feature-bypass)
# Or only the ones you name, e.g. scripts/screenshots.sh light-de. "check-de" opens every section and
# saves to build/check/ instead, to see that a translation fits; "stuck" previews the inline Reset Audio button,
# "muted" and "muted-dark" the output muted, "boost" and "boost-dark" sliders up to 200%, "short" a screen the menu doesn't fit on, "settings-<tab>[-dark]" the Settings window (general, devices, effects, advanced, about), "settings-effects-off[-dark]" Effects with crossfeed and EQ off,
# "effects", "effects-dark" and "effects-collapsed" Mono, and EQ under the output in use ("effects-blocked" when macOS blocks them,
# "effects-zero" and "effects-muted" with the speakers' volume at zero or muted),
# "menu-output" and "menu-eq" an open menu, "menu-output-long" and "menu-eq-long" with very long names,
# "update" and "updating" the About tab when there's a new version, "updated" the menu after an update and "notes" and
# "update-notes" the notes in About (SHOT_LANG=de for another language, also for "settings-<tab>"),
# "meter", "meter-high", "meter-over" and "meter-muted" the level meter, each also with "-dark",
# "suggest" the headroom suggestion, "suggest-both" with EQ too and their rows open, "suggest-small" for less than 0.1 dB,
# "suggest-closed" its sign with the sections closed, each also with "-dark" and SHOT_LANG,
# "pinned" and "connecting" a Bluetooth device kept in the list while disconnected.
[ $# -gt 0 ] && shots=("$@")

# The wallpaper stays out of the repo; it's read from this Mac (macOS 26 keeps Tahoe's in a system extension).
find_wallpaper() { find /System/Library/ExtensionKit/Extensions/*Wallpaper*.appex "/System/Library/Desktop Pictures" "$HOME/Library/Application Support/com.apple.mobileAssetDesktop" \
  -iname "*Tahoe*$1*.heic" -not -path "*/.thumbnails/*" 2>/dev/null | head -1 || true; }  # missing folders are fine
LIGHT="${WALLPAPER_LIGHT:-$(find_wallpaper Light)}"
DARK="${WALLPAPER_DARK:-$(find_wallpaper Dark)}"

for shot in "${shots[@]}"; do
  lang=en
  case "$shot" in light|dark|*-collapsed|feature-*|stuck|pinned|connecting|short|boost*|muted*|meter*|effects*|suggest*|settings-*|menu-*) ;; light-*|check-*) lang="${shot#*-}" ;; esac
  out="docs/images/panel-$shot.png"
  args=(--demo -AppleLanguages "($lang)")
  case "$shot" in light*) args+=(--light) ;; esac
  case "$shot" in *collapsed) args+=(--collapsed) ;; esac
  case "$shot" in stuck) mkdir -p build/check; out="build/check/stuck.png"; args+=(--light --collapsed --stuck) ;; esac
  case "$shot" in pinned) mkdir -p build/check; out="build/check/pinned.png"; args+=(--light --pinned --expanded) ;; esac
  case "$shot" in connecting) mkdir -p build/check; out="build/check/connecting.png"; args+=(--connecting) ;; esac
  case "$shot" in short) mkdir -p build/check; out="build/check/short.png"; args+=(--light --expanded --short --update) ;; esac
  case "$shot" in boost*) mkdir -p build/check; out="build/check/$shot.png"; args+=(--boost); [ "$shot" = boost ] && args+=(--light) ;; esac
  case "$shot" in muted*) mkdir -p build/check; out="build/check/$shot.png"; args+=(--collapsed --muted); [ "$shot" = muted ] && args+=(--light) ;; esac
  case "$shot" in meter*) mkdir -p build/check; out="build/check/$shot.png"; args+=(--collapsed --meter)
    case "$shot" in *-high*) args+=(--meter-high) ;; *-over*) args+=(--meter-over) ;; *-muted*) args+=(--muted) ;; esac
    case "$shot" in *-dark) ;; *) args+=(--light) ;; esac ;; esac
  case "$shot" in suggest*) mkdir -p build/check; lang="${SHOT_LANG:-en}"; out="build/check/$shot-$lang.png"
    args=(--demo -AppleLanguages "($lang)" --crossfeed --meter --meter-over)
    case "$shot" in *-small*|*-closed*) ;; *) args+=(--over) ;; esac
    case "$shot" in *-both*) args+=(--effects --effects-open) ;; *-small*) args+=(--over-small) ;; *-closed*) args+=(--over-small --collapsed) ;; esac
    case "$shot" in *-dark) ;; *) args+=(--light) ;; esac ;; esac
  case "$shot" in effects*) mkdir -p build/check; out="build/check/$shot.png"; args+=(--effects)
    case "$shot" in *-blocked*) args+=(--blocked) ;; *-zero*) args+=(-sideVolume 0) ;; *-muted*) args+=(--side-muted) ;; esac
    case "$shot" in *-dark) ;; *) args+=(--light) ;; esac ;; esac
  menu=""  # height of the panel with its wallpaper, for shots of an open menu
  case "$shot" in menu-*) mkdir -p build/check; lang="${SHOT_LANG:-en}"; out="build/check/$shot-$lang.png"
    args=(--demo -AppleLanguages "($lang)" --light --effects)
    case "$shot" in menu-eq*) menu=480; args+=(--effects-open -click 348,170) ;; *) menu=844; args+=(-click 349,619) ;; esac
    case "$shot" in *-long) args+=(--long-names) ;; esac ;; esac
  crop=""  # left, top, width and height in points, for the README's feature pictures
  case "$shot" in feature-*) out="docs/images/$shot.png"; args+=(--light)
    case "$shot" in *-apps) crop="30 545 380 212" ;; *-eq) menu=480; crop="0 115 474 264"; args+=(--effects --crossfeed --effects-open -click 348,198) ;;
      *-levels) crop="30 0 380 216"; args+=(--crossfeed --meter --meter-over --over) ;; *-bypass) crop="1 576 438 245"; args+=(--bypass) ;;
      *-output) menu=560; crop="60 206 590 330"; args+=(--apps-only -click 349,251) ;; esac ;; esac
  case "$shot" in settings-*) mkdir -p build/check; lang="${SHOT_LANG:-en}"; out="build/check/$shot-$lang.png"
    [ "$shot-$lang" = settings-devices-en ] && out="docs/images/settings-devices.png"  # in the README
    tab="${shot#settings-}"; tab="${tab%-dark}"
    args=(--demo -AppleLanguages "($lang)" --settings "${tab%-off}" --pinned -outputPriority "(demo.90002, demo.90003, demo.90007, demo.90001)")
    case "$tab" in general) args+=(--meter) ;; effects) args+=(--effects --crossfeed) ;; advanced) args+=(--bypass-button) ;; esac
    case "$shot" in *-dark) ;; *) args+=(--light) ;; esac ;; esac
  case "$shot" in update|updating) mkdir -p build/check; lang="${SHOT_LANG:-en}"; out="build/check/$shot-$lang.png"
    args=(--demo -AppleLanguages "($lang)" --light --settings about "--$shot") ;; esac
  case "$shot" in updated|notes|update-notes) mkdir -p build/check; lang="${SHOT_LANG:-en}"; out="build/check/$shot-$lang.png"
    args=(--demo -AppleLanguages "($lang)" --light)
    case "$shot" in updated) args+=(--updated) ;; notes) args+=(--settings about --notes) ;; *) args+=(--settings about --update --notes) ;; esac ;; esac
  case "$shot" in check-*) mkdir -p build/check; out="build/check/$lang.png"
    args+=(--light --expanded -outputPriority "(demo.90002, demo.90005)") ;; esac
  wallpaper="$DARK"
  for a in "${args[@]}"; do [ "$a" = --light ] && wallpaper="$LIGHT"; done
  [ -n "$wallpaper" ] && args+=(-wallpaper "$wallpaper")
  ok=""
  case "$out" in build/check/*) args+=(--white); rm -f "$out" ;; esac  # a plain white backdrop for test pictures
  for _try in 1 2 3; do
    start_demo "${args[@]:1}"
    sleep 1  # let it settle
    if [ -n "$menu" ]; then
      sleep 0.5
      if read -r wid h w y x < <("$TOOLS/menu-frames" "$pid" "$menu"); then
        take "$wid" "$out"
        sips -c $((h * 2)) $((w * 2)) --cropOffset $((y * 2)) $((x * 2)) "$out" >/dev/null
        ok=1
      fi
      stop_demo
      [ -n "$ok" ] && break
      continue
    fi
    take "$wid" "$out"
    stop_demo
    # The demo window is 440 points wide (SampleDesktop in Demo.swift); any other width means it was caught mid-animation or in Stage Manager.
    width="$(sips -g pixelWidth "$out" | awk '/pixelWidth/ {print $2}')"
    [ $((width % 440)) = 0 ] && { ok=1; break; }
  done
  [ -n "$ok" ] || { echo "$out: the demo window kept changing size"; exit 1; }
  if [ -n "$crop" ]; then
    read -r x y w h <<< "$crop"
    sips -c $((h * 2)) $((w * 2)) --cropOffset $((y * 2 + 1)) $((x * 2 + 1)) "$out" >/dev/null
  fi
  case "$out" in docs/images/panel-*|docs/images/feature-*)  # the wallpaper makes PNGs large; JPEG at this quality looks the same
    sips -s format jpeg -s formatOptions 90 "$out" --out "${out%.png}.jpg" >/dev/null
    rm "$out"; out="${out%.png}.jpg" ;;
  esac
  echo "$out"
done
