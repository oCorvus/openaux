#!/bin/bash
# Fails if private words (the owner's name, Mac username, etc.) appear in tracked files or a commit message.
# The words are never stored in the repo: they come from the PRIVATE_TERMS environment variable
# (a GitHub Actions secret in CI) or the untracked file .private-terms, one per line, case-insensitive.
#   scripts/check-private.sh            check tracked files (and binary files' text)
#   scripts/check-private.sh MSGFILE    also check a commit message file
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
terms="${PRIVATE_TERMS:-}"
[ -z "$terms" ] && [ -f .private-terms ] && terms="$(cat .private-terms)"
if [ -z "$terms" ]; then echo "check-private: no terms configured, skipping"; exit 0; fi
patterns="$(mktemp)"; trap 'rm -f "$patterns"' EXIT
printf '%s\n' "$terms" | sed '/^[[:space:]]*$/d' > "$patterns"
found=0
if git ls-files -z | xargs -0 grep -a -i -l -F -f "$patterns" -- 2>/dev/null; then found=1; fi
if [ $# -ge 1 ] && grep -a -i -q -F -f "$patterns" "$1"; then echo "(commit message)"; found=1; fi
if [ $found -ne 0 ]; then echo "check-private: private words found in the files above. Remove them before committing."; exit 1; fi
echo "check-private: clean"
