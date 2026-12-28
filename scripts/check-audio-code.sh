#!/bin/bash
# Checks the parts of the audio code that need no sound: the EQ file reader, the filters, crossfeed, the drift buffer, how menus shorten names, and which device an app keeps.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
swiftc -O -suppress-warnings Sources/OpenAux/{DeviceEffectsFile,EQProfile,Crossfeed,SoundEffect,DriftBuffer,ShortName,OwnOutput}.swift Tests/Checks/main.swift -o "$out/checks"
"$out/checks"
