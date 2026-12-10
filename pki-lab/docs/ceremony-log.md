## 2026-12-04: Root CA certificate
- Token: root-ca, key label root-key (EC P-384, generated in token, non-extractable)
- Subject: O=PKI Lab, CN=PKI Lab Root CA
- Validity: 10 years, pathlen:1, keyCertSign + cRLSign
- SHA-256 fingerprint: DF:53:29:28:CA:AB:87:2E:7F:1D:9E:85:EE:B6:53:15:04:28:6F:F2:B9:34:15:0A:30:AB:51:D3:56:5B:66
- Note: the cert was built with the public key read from the token via pkcs11-tool,
  because the provider exports the key with explicit EC parameters (non-standard).


## 2026-12-08: Issuing CA certificate signed by Root
- Signer: Root CA key (token root-ca, label root-key)
- Subject: O=PKI Lab, CN=PKI Lab Issuing CA
- Serial: 51CD9F84D7494AAD65EDED0E18A9BC64
- Validity: Dec  8 05:52:57 2026 GMT to Dec  7 05:52:57 2031 GMT
- SHA-256 fingerprint: C6:44:4D:92:BA:61:43:62:6C:D5:31:E8:DE:94:EE:A6:C5:DD:24:07:B1:1A:09:D0:23:28:C3:6C:7C:79:96:22
- Constraints: CA:TRUE, pathlen:0; keyCertSign + cRLSign
- Public key SHA-256 (DER): 15763ab48b2553ab66ce30f29b2fed62ed23797caef0660c6f88dc682e29e8e6
- CRL / AIA: http://localhost:8080/root.crl and /root.crt
- Checks: possession proven by a signature from the issuing token verified against the cert; pathlen:0 confirmed by a failing test chain
- Note: built with x509 -force_pubkey and no CSR, because the provider exports keys with explicit EC parameters.
  The Root's index.txt entry was added by hand.

## 2026-12-08: Revocation (Phase 5)
- Root CRL: signed with the Root token (second use of the Root key, a ceremony). Number 0x01, valid Dec  8 11:38:44 2026 GMT to Dec  8 11:38:44 2027 GMT. Lists no revoked certificates.
- Issuing CRL: signed inside the Issuing token. Number 0x01, valid Dec  8 11:59:57 2026 GMT to Jan  7 11:59:57 2027 GMT. Lists 3 entries.
- Revoked (reason keyCompromise):
  - 368F5EBCFDDB439100323F0DB6E5B8694381A66F, CN=evil.localhost (CA:FALSE, from the copy test), 2026-12-08 11:44:01Z
  - 4DB65FD7509E4187EA42A941114CD67CB2F001DD, CN=evil.localhost (CA:TRUE, from the copyall test, file kept only in ca/issuing/newcerts), 11:45:35Z
  - 615F013C8F62C6B84BE22E66FC0E71D2015EFB4E, CN=revoked.localhost, 11:46:14Z
- Control: CN=localhost (148CF892...AAB4) stays valid and validates with -crl_check_all.
- Failure modes reproduced (2026-12-10): error 23 certificate revoked; error 3 no CRL (depth 0 = Issuing CRL missing, depth 1 = Root CRL missing); error 12 CRL expired (the good certificate fails).
- Config tidy: duplicate private_key / crl_extensions / [crl_ext] lines removed from the Root and Issuing configs.
- Expiry dates to watch: Issuing CRL 2027-01-07, server cert 2027-03-08, Root CRL 2027-12-08.
- Note: the published pub/issuing.crl predates one extra CRL number consumed by the expiry test.

## 2026-12-10: Backup, disaster and restore (Phase 6)
- Backup: pki-backup-20261210T075234Z.tar.gpg, SHA-256 1c7cc122cb19c61463a592f1c5d03fe5a7435ea53aeac253f1aa33358751ebeb, 19877 bytes. gpg symmetric AES-256 over a tar of tokens/, ca/ (configs, ledgers, issued certs), certs/, pub/, docs/, conf/, scripts/ and env.sh. PIN files and server keys are excluded. The unencrypted tar is deleted by the script.
- Baseline recorded before the drill:
  - root-ca token serial e6a4c0beccd7d15e, public key SHA-256 3298292acad62bd9b07aac105c04c06956c46b807439277dd6772ab58f529850
  - issuing-ca token serial bf99da12350f4397, public key SHA-256 15763ab48b2553ab66ce30f29b2fed62ed23797caef0660c6f88dc682e29e8e6
- Disaster (2026-12-10 07:54:49Z): tokens and ledgers MOVED aside, never deleted. The CA was unusable: no slot found for root-ca.
- Restore into a fresh directory: checksum verified, decrypted, token paths rewritten, user PINs entered at prompts.
- Drill history:
  1. Restore with typed PINs failed (CKR_PIN_INCORRECT): the password-manager entries did not match the real PINs.
  2. SO-PIN recovery demonstrated on a throwaway copy: the SO PIN set a new user PIN and the keys survived. In SoftHSM the SO PIN is effectively equivalent to user access, so protect it equally.
  3. Restore with the original PIN files (backup proven in isolation): 16/16 checks passed.
  4. Restore with typed PINs again: 12/16. Signing, CRLs and issuance passed, but the pkcs11-tool steps failed. Each entry carried one extra non-hex character, which the OpenSSL provider tolerated and pkcs11-tool did not.
  5. After cleaning the entries (32 bytes each) and with restore.sh now printing the byte count of each PIN entered: 16/16 checks passed.
- Final proof (16/16): token serials match the baseline; both restored public keys match the ORIGINAL root.crt and issuing.crt; keys still non-extractable; restored keys sign and the signatures verify against the original certificates; the restored Issuing ledger produced a CRL with 3 revoked entries; both new CRLs verify against the original chain; the good certificate validates and the revoked one is rejected; the restored Issuing CA issued a new certificate that validates. These test writes happened inside the restore directory only.
- Credentials verified against the password manager: root and issuing user PINs (by restore), root and issuing SO PINs, and the gpg passphrase.
- Originals checked after the drill: baseline diff clean, tokens intact.
- Off-machine copy of archive and .sha256: offsite, checksum verified there.
- Operational reminders: both CRLs expire (Issuing 2027-01-07, Root 2027-12-08), so regenerate and republish after any restore; server certificate expires 2027-03-08.
- Known deviations: keys carry usage flags beyond sign (harmless for ECDSA); openssl commands using the pkcs11 provider exit 139 at shutdown (SoftHSM crash in C_CloseSession), so scripts judge by output.
- Real HSMs differ: backup is usually wrapped-key export or paired devices, not a file copy.
