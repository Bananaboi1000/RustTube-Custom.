#!/bin/bash
# Says which files an app is made from: tools/source.sh iphone | android
# The same after an unchanged merge. Only what gets into that app counts, so that a change
# for one phone doesn't need a new build for the other.
set -euo pipefail
cd "$(dirname "$0")/.."
case "$1" in
  iphone) files=(app core project.yml Cargo.toml Cargo.lock rust-toolchain.toml) ;;
  android) files=(android core app/Resources Cargo.toml Cargo.lock) ;;
  *) echo "tools/source.sh iphone | android" >&2; exit 1 ;;
esac
git ls-tree -r HEAD -- "${files[@]}" | grep -v $'\t.*\\.md$' | git hash-object --stdin
