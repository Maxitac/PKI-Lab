# Backup and restore runbook

## What is backed up
tokens/ (both SoftHSM tokens), ca/ (configs, ledgers, issued certs), certs/, pub/ (CRLs), docs/, conf/, scripts/, env.sh.
NOT backed up: secrets/ (PINs), server/ (server software keys).

## Rules
- The archive is AES-256 gpg encrypted. Store the passphrase and all four PINs in the password manager, never with the archive.
- Keep at least one copy off this machine.
- A backup counts only after a restore has been verified (scripts/verify-restore.sh).
- Stop everything using the tokens before backing up.

## Backup
scripts/backup.sh   ->   backup/pki-backup-<utc>.tar.gpg and .sha256

## Restore (disaster)
1. scripts/restore.sh backup/<file>.tar.gpg <new-dir>   (checks sha256, decrypts, rewrites token paths, asks for the two user PINs)
2. scripts/verify-restore.sh <new-dir>   (all lines must PASS)
3. Work from <new-dir> from then on (cd <new-dir> && source env.sh issuing).

## Notes
- A SoftHSM token is a directory of files, so backup is a file copy. Real HSMs usually need wrapped-key or paired-device backup.
- Token serial numbers and slot IDs survive a restore; that is how verify-restore recognises the same token.
- CRLs expire: after a restore, regenerate both CRLs and republish them.
