#!/usr/bin/env bash
# Record facts a correct restore must reproduce -> docs/baseline.txt
set -eu
cd "$(dirname "$0")/.."
. scripts/lib.sh
out=docs/baseline.txt
: > "$out"
for t in root issuing; do
  . ./env.sh "$t" >/dev/null
  label=$t-ca
  serial=$(tokens | awk -v l="$label" '$1==l{print $2}')
  tp=$(tokpub "$label" "$t-key" "secrets/$t.user.pin")
  cp_=$(certpub "certs/$t.crt")
  [ -n "$serial" ] && [ "$tp" = "$cp_" ] || { echo "baseline check failed for $t" >&2; exit 1; }
  echo "token $label $serial" >> "$out"
  echo "pubkey $t-key $tp" >> "$out"
  echo "certpub $t.crt $cp_" >> "$out"
done
cat "$out"
