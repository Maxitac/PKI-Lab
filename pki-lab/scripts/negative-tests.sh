#!/usr/bin/env bash
# Failure cases.  Usage: scripts/negative-tests.sh ARCHIVE.tar.gpg RESTORED_DIR
set -u
arc=${1:?usage: negative-tests.sh ARCHIVE.tar.gpg RESTORED_DIR}
T=$(realpath "${2:?usage: negative-tests.sh ARCHIVE.tar.gpg RESTORED_DIR}")

echo "== corrupt archive: the checksum must catch it"
d=$(mktemp -d); cp "$arc" "$arc.sha256" "$d/"
printf '\xff' | dd of="$d/$(basename "$arc")" bs=1 seek=200 conv=notrunc status=none
if ( cd "$d" && sha256sum -c "$(basename "$arc").sha256" ); then echo "UNEXPECTED: corruption not detected"; else echo "OK: corruption detected"; fi
rm -rf "$d"

echo "== wrong PIN on the RESTORED root token (one attempt only; never repeat this on the original)"
cd "$T"; . ./env.sh root >/dev/null
pkcs11-tool --module "$P11" --token-label root-ca --login --pin 00000000 --list-objects 2>&1 | grep -E 'CKR_|error' || echo "no CKR error seen?"
