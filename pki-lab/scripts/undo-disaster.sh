#!/usr/bin/env bash
# Put the most recent disaster-* set back.
set -eu
cd "$(dirname "$0")/.."
d=$(ls -d disaster-* 2>/dev/null | sort | tail -n 1)
[ -n "$d" ] || { echo "nothing to undo" >&2; exit 1; }
if [ -e tokens ]; then
  rmdir tokens/root tokens/issuing tokens || { echo "tokens/ is not empty; refusing" >&2; exit 1; }
fi
mv "$d/tokens" tokens
for c in root issuing; do
  [ ! -e ca/$c/db ] && [ ! -e ca/$c/newcerts ] || { echo "ca/$c/db exists; refusing" >&2; exit 1; }
  mv "$d/ca/$c/db" "$d/ca/$c/newcerts" ca/$c/
done
echo "Restored the originals from $d (you can delete that folder once you are happy)."
