#!/usr/bin/env bash
# Archive tokens + CA state, encrypt, checksum.  Usage: scripts/backup.sh
set -eu
cd "$(dirname "$0")/.."
if pgrep -f 's_server|pkcs11-tool|softhsm2-util' >/dev/null; then
  echo "Something is using the tokens; stop it first." >&2; exit 1
fi
scripts/baseline.sh >/dev/null
name="pki-backup-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p backup; chmod 700 backup
trap 'rm -f "backup/$name.tar"' EXIT          # the unencrypted tar never survives
tar --create --file "backup/$name.tar" tokens ca certs pub docs conf scripts env.sh
echo "files in archive: $(tar --list --file "backup/$name.tar" | wc -l)"
gpg --symmetric --cipher-algo AES256 --output "backup/$name.tar.gpg" "backup/$name.tar"
( cd backup && sha256sum "$name.tar.gpg" > "$name.tar.gpg.sha256" )
echo "Backup: backup/$name.tar.gpg (+ .sha256)"
echo "NOW: copy both off this machine. Keep the gpg passphrase and the PINs in your password manager, NOT with the backup."
