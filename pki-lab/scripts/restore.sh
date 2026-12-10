#!/usr/bin/env bash
# Restore an encrypted backup into a NEW directory.
# Usage: scripts/restore.sh ARCHIVE.tar.gpg TARGET_DIR   (COPY_PINS_FROM=dir skips the PIN prompts)
set -euo pipefail
arc=${1:?usage: restore.sh ARCHIVE.tar.gpg TARGET_DIR}
dst=$(realpath -m "${2:?usage: restore.sh ARCHIVE.tar.gpg TARGET_DIR}")
[ ! -e "$dst" ] || { echo "$dst already exists; refusing" >&2; exit 1; }
if [ -f "$arc.sha256" ]; then
  ( cd "$(dirname "$arc")" && sha256sum -c "$(basename "$arc").sha256" )
else
  echo "WARNING: no checksum file next to the archive" >&2
fi
mkdir -p "$dst"; chmod 700 "$dst"
gpg --decrypt "$arc" | tar --extract --directory "$dst" --file -
for t in root issuing; do
  cat > "$dst/conf/$t.softhsm2.conf" <<CONF
directories.tokendir = $dst/tokens/$t
objectstore.backend = file
log.level = INFO
CONF
done
chmod 700 "$dst/tokens" "$dst"/tokens/*
mkdir -p "$dst/secrets"; chmod 700 "$dst/secrets"
for t in root issuing; do
  if [ -n "${COPY_PINS_FROM:-}" ]; then
    install -m 600 "$COPY_PINS_FROM/$t.user.pin" "$dst/secrets/$t.user.pin"
  else
    read -rsp "$t user PIN (from your password manager): " pin; echo
    echo "  (received $(printf "%s" "$pin" | wc -c) bytes)"
    ( umask 077; printf '%s' "$pin" > "$dst/secrets/$t.user.pin" )
  fi
done
echo "Restored into $dst. Next: scripts/verify-restore.sh $dst"
