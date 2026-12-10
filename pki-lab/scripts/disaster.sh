#!/usr/bin/env bash
# Simulate losing the CA. MOVES (never deletes) tokens and ledgers aside.
set -eu
cd "$(dirname "$0")/.."
ls backup/pki-backup-*.tar.gpg >/dev/null 2>&1 || { echo "No backup found; refusing." >&2; exit 1; }
[ "${1:-}" = "--yes" ] || { echo "This moves tokens/ and ca/*/db aside. Re-run with --yes."; exit 1; }
aside="disaster-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$aside/ca/root" "$aside/ca/issuing"
mv tokens "$aside/tokens"
mv ca/root/db ca/root/newcerts "$aside/ca/root/"
mv ca/issuing/db ca/issuing/newcerts "$aside/ca/issuing/"
mkdir -p tokens/root tokens/issuing; chmod 700 tokens tokens/root tokens/issuing
. scripts/lib.sh
. ./env.sh root >/dev/null
echo "--- initialised tokens visible now (expect none):"; tokens || true
echo "--- trying to use the Root key:"
pkcs11-tool --module "$P11" --token-label root-ca --login --pin "$(cat secrets/root.user.pin)" --list-objects 2>&1 | head -n 3 || true
echo "Originals are in $aside (put them back with scripts/undo-disaster.sh)"
