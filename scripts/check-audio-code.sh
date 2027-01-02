#!/bin/bash
# Checks the parts of the audio code that need no sound: the EQ file reader, the filters, crossfeed, headroom, the limiter, the drift buffer, the level meter, how menus shorten names, which device an app keeps, and which apps skip OpenAux.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
swiftc -O -suppress-warnings Sources/OpenAux/{BufferSize,DeviceEffectsFile,EQProfile,Crossfeed,SoundEffect,DriftBuffer,BoostLimiter,GapFiller,HeldPeak,MeterLevel,ShortName,OwnOutput,SkipRules}.swift Tests/Checks/main.swift -o "$out/checks"
"$out/checks"
