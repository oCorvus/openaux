# Shared by screenshots.sh and manual-shots.sh, which set APP to the demo build and source this. A plain backdrop hides the
# whole screen (every display, with the menu bar and the Dock) from before the first picture until after the last one.
# A picture is only saved if it was covered before and after capturing; otherwise the run stops. Double-click the backdrop to stop.
TOOLS="$PWD/build/check/tools"; mkdir -p "$TOOLS"
for tool in window-id menu-frames covered; do
  [ "$TOOLS/$tool" -nt "scripts/$tool.swift" ] || swiftc -suppress-warnings "scripts/$tool.swift" -o "$TOOLS/$tool"
done
pid=""; backdrop=""; wid=""
SHOT_ARGS=(--shot -parent "$$")  # the demo quits by itself if this script is gone
[ -n "${SHORT_BACKDROP:-}" ] && SHOT_ARGS+=(--short-backdrop)  # to test the check: 2 points at the bottom stay uncovered
trap 'for p in $pid $backdrop; do kill "$p" 2>/dev/null || true; done; rm -f "$TOOLS/capture.png"' EXIT

newest() { pgrep -nf "$APP/Contents/MacOS/" || true; }

start_backdrop() {
  open -g -n "$APP" --args --demo --backdrop "${SHOT_ARGS[@]}"
  for _ in $(seq 40); do
    sleep 0.25; backdrop="$(newest)"
    [ -n "$backdrop" ] && "$TOOLS/window-id" "$backdrop" >/dev/null 2>&1 && return
  done
  echo "the backdrop didn't appear"; exit 1
}

# start_demo <demo options...>: sets pid and wid
start_demo() {
  [ -n "$backdrop" ] || start_backdrop
  open -g -n "$APP" --args --demo "$@" "${SHOT_ARGS[@]}"
  pid=""; wid=""
  for _ in $(seq 40); do
    sleep 0.25; pid="$(newest)"
    [ "$pid" = "$backdrop" ] && pid=""
    [ -n "$pid" ] && wid="$("$TOOLS/window-id" "$pid" 2>/dev/null || true)"
    [ -n "$wid" ] && return
  done
  echo "the demo window didn't appear"; exit 1
}

stop_demo() { kill "$pid" 2>/dev/null || true; pid=""; }

# take <window ID> <file>
take() {
  local temp="$TOOLS/capture.png"; rm -f "$temp"
  if "$TOOLS/covered" "$pid" "$backdrop" && screencapture -x -o -l "$1" "$temp" && "$TOOLS/covered" "$pid" "$backdrop" && [ -s "$temp" ]; then
    mv "$temp" "$2"
  else
    rm -f "$temp"; echo "$2: not saved"; exit 1
  fi
}
