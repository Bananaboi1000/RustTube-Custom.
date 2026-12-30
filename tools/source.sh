#!/bin/bash
# Says which files a build is made from: tools/source.sh
# The same after an unchanged merge. The two lists don't count, because Publish itself
# changes them, and the button for the other app has to go on working.
set -euo pipefail
cd "$(dirname "$0")/.."
git ls-tree -r HEAD | grep -vE $'\t(feather|android)\\.json$' | git hash-object --stdin
