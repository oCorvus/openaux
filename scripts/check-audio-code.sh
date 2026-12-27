#!/bin/bash
# Checks the parts of the audio code that need no sound: the EQ file reader, the filters, the drift buffer, and how menus shorten names.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
swiftc -O -suppress-warnings Sources/OpenAux/{DeviceEffectsFile,EQProfile,SoundEffect,DriftBuffer,ShortName}.swift Tests/Checks/main.swift -o "$out/checks"
"$out/checks"
