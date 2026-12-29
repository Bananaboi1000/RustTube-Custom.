#!/bin/bash
# Puts files of a build into the draft release `test-build`: tools/handout.sh <folder> <names>
# A folder of pictures becomes a .zip. What is not there is left out.
set -euo pipefail
from=$(cd "$1" && pwd)
shift
out=$(mktemp -d)
for name in "$@"; do
  # An artifact lies in a folder with its own name, or directly there.
  found=$(find "$from" -maxdepth 2 -name "$name" | sort -r | head -1)
  if [ -z "$found" ]; then
    echo "$name is not there"
  elif [ -f "$found" ]; then
    cp "$found" "$out/"
  elif [ -f "$found/$name" ]; then
    cp "$found/$name" "$out/"
  else
    (cd "$found" && zip -qr "$out/$name.zip" .)
  fi
done
ls -l "$out"
gh release view test-build > /dev/null 2>&1 || gh release create test-build --draft --title "Test build" --notes "The newest build of a pull request, for trying."
gh release upload test-build "$out"/* --clobber
