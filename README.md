# PKI Lab: a two-tier CA with keys in SoftHSM

A local, hands-on public key infrastructure built for learning:

- a **Root CA** and an **Issuing CA**, each with its private key generated inside its own SoftHSM token,
- a **server certificate** issued from that chain and served over local TLS,
- a **revoked certificate** that fails validation, with CRLs signed inside the HSM,
- an **encrypted token backup** that was destroyed, restored and proven to work,
- an **interactive demo app** (`scripts/pki-demo.sh`) that replays the key ideas safely.

Everything was built step by step on Ubuntu with OpenSSL 3.5.5, `pkcs11-provider` 1.2.0 and SoftHSM 2.6. The exact record of what was done, with serials and fingerprints, is in `docs/ceremony-log.md`.

> This is a teaching lab. SoftHSM is software: its "HSM" protections are file encryption and PINs, not tamper-resistant hardware. See [What this lab is not](#what-this-lab-is-not).

---

## Contents

1. [Architecture](#architecture)
2. [Repository layout](#repository-layout)
3. [Prerequisites and setup](#prerequisites-and-setup)
4. [Working in the lab](#working-in-the-lab)
5. [Design decisions](#design-decisions)
6. [Certificate profiles](#certificate-profiles)
7. [The build, phase by phase](#the-build-phase-by-phase)
8. [Operations](#operations)
9. [The demo app](#the-demo-app)
10. [Known quirks and deviations](#known-quirks-and-deviations)
11. [Troubleshooting](#troubleshooting)
12. [What this lab is not](#what-this-lab-is-not)
13. [Reference values](#reference-values)
14. [Ideas for extending it](#ideas-for-extending-it)
15. [References](#references)

---

## Architecture

Every private-key operation travels the same chain of layers. When something fails, the **first broken layer** is the real problem.

```
openssl / pkcs11-tool            the clients: "sign this", "list objects"
        |
pkcs11 provider (pkcs11.so)      translates OpenSSL calls into PKCS#11 calls
        |
libsofthsm2.so                   the PKCS#11 module (a software HSM)
        |
token (a folder of files)        holds the key objects, locked by PINs
```

Configuration files connect the layers:

| File | Connects | Purpose |
|---|---|---|
| `ca/<ca>/openssl.cnf` (via `OPENSSL_CONF`) | OpenSSL to provider | Loads the pkcs11 provider and holds that CA's settings |
| `conf/<ca>.softhsm2.conf` (via `SOFTHSM2_CONF`) | module to token | Says where that CA's token folder is |
| PKCS#11 URI + PIN file | request to key | `pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:...` |

The trust hierarchy:

```
Root CA (token: root-ca, key: root-key)         self-signed, pathlen:1
   |
Issuing CA (token: issuing-ca, key: issuing-key)  signed by Root, pathlen:0
   |
server certificate (software key)                 signed by Issuing CA
```

The Root signs only the Issuing CA's certificate and CRLs, and is otherwise treated as offline.

## Repository layout

```
pki-lab/
  README.md
  env.sh                  source env.sh [scratch|root|issuing]
  conf/                   per-token SoftHSM configs, CSR configs
  ca/
    root/    openssl.cnf  db/ (index.txt, crlnumber)  newcerts/
    issuing/ openssl.cnf  db/ (index.txt, crlnumber)  newcerts/
  certs/                  root.crt issuing.crt server.crt fullchain.pem ca-chain.pem
                          revoked.crt evil.crt, public-key exports
  pub/                    root.crl issuing.crl crls.pem (what a CA would publish)
  docs/                   ceremony-log.md  baseline.txt  backup-restore.md
                          pki-essentials.md (one-page summary)
  scripts/                lib.sh baseline.sh backup.sh disaster.sh undo-disaster.sh
                          restore.sh verify-restore.sh negative-tests.sh pki-demo.sh

  # gitignored, never committed
  secrets/                PIN files (mode 600)
  tokens/                 the SoftHSM token folders: root/ issuing/
  server/                 server and test private keys
  backup/                 encrypted archives
  demo-transcripts/  disaster-*/  restore-*/  verify.log  p11prov.log
```

`.gitignore` must keep `secrets/`, `tokens/`, `server/`, `*.key`, `backup/` and the scratch folders out of version control. Check `git status --short` before every commit.

## Prerequisites and setup

Ubuntu with:

```bash
sudo apt install softhsm2 opensc p11-kit gnutls-bin openssl gnupg curl
apt-cache policy pkcs11-provider      # install it if packaged; otherwise build latchset/pkcs11-provider
```

- OpenSSL **3.x** is required (providers replaced the deprecated engine interface). The lab used 3.5.5.
- `pkcs11-tool` comes from OpenSC; `softhsm2-util` from SoftHSM.
- On Debian-family systems the module is `/usr/lib/x86_64-linux-gnu/softhsm/libsofthsm2.so` and the provider plugin is `/usr/lib/x86_64-linux-gnu/ossl-modules/pkcs11.so`. `env.sh` sets `P11` to the first of these.

Quick health check once the lab exists: `scripts/pki-demo.sh 1` (the Doctor module).

## Working in the lab

```bash
cd ~/Documents/PKI/pki-lab
source env.sh root        # or: issuing, scratch
```

`env.sh` sets four variables for the chosen CA: `LAB`, `P11`, `SOFTHSM2_CONF` and `OPENSSL_CONF`. These last for one terminal session. **Always source `env.sh` in a new terminal**, and `unset OPENSSL_CONF SOFTHSM2_CONF` when you are done, because `OPENSSL_CONF` changes the behavior of every OpenSSL command in that shell.

Helper functions live in `scripts/lib.sh`: `tokens` (label and serial of each token), `tokpub` (hash of a token's public key), `certpub` (hash of a certificate's public key), and `ossl` (runs a command and treats exit 139 as success, see the quirks section).

## Design decisions

| Decision | Choice | Why |
|---|---|---|
| Tokens | One per CA (`root-ca`, `issuing-ca`) | Mimics separate HSMs; lets the Root be treated as offline |
| Key generation | Inside the token, non-extractable, sensitive | The point of an HSM: you can use the key but never copy it out |
| CA algorithm | ECDSA P-384 with SHA-384 | Modern, small, widely supported |
| Leaf algorithm | ECDSA P-256 in a software file | What a real web server uses |
| OpenSSL integration | `pkcs11-provider` with PKCS#11 URIs | The `-engine` interface is deprecated |
| PINs | 32 random hex characters, in mode-600 files, one set per token | Strong, and never typed on a shell prompt by habit |
| Serial numbers | Random, at least 64 bits (we used 128-160) | Unpredictable serials are a baseline requirement for public CAs |
| Leaf lifetime | 90 days | Short lifetimes limit the damage of a stolen key |
| Revocation | CRLs signed inside the HSM | Simple, and teaches the failure modes |
| Trust | `--cacert certs/root.crt`, never installed system-wide | A root without name constraints is trusted for every site once installed |
| Backup | gpg AES-256 over a tar, plus a SHA-256 checksum | A token is a folder of files, so backup is a file copy |

## Certificate profiles

| | Root CA | Issuing CA | Server |
|---|---|---|---|
| Subject | `O=PKI Lab, CN=PKI Lab Root CA` | `O=PKI Lab, CN=PKI Lab Issuing CA` | `O=PKI Lab, CN=localhost` |
| Signed by | itself | Root | Issuing CA |
| Key | P-384, in `root-ca` token | P-384, in `issuing-ca` token | P-256, software file |
| Validity | 10 years | 5 years | 90 days |
| basicConstraints | critical, CA:TRUE, pathlen:1 | critical, CA:TRUE, pathlen:0 | critical, CA:FALSE |
| keyUsage | critical, keyCertSign, cRLSign | critical, keyCertSign, cRLSign | critical, digitalSignature |
| extendedKeyUsage | none | none | serverAuth |
| SAN | none | none | `localhost`, `127.0.0.1`, `::1` |
| SKI / AKI | SKI | SKI, AKI = Root's SKI | SKI, AKI = Issuing CA's SKI |
| CRL URL | none | `http://localhost:8080/root.crl` | `http://localhost:8080/issuing.crl` |
| AIA (CA issuers) | none | `http://localhost:8080/root.crt` | `http://localhost:8080/issuing.crt` |

The CRL and AIA URLs are baked into the certificates but **nothing serves them** in this lab; validation uses the CRL files in `pub/` directly. Serving `pub/` over HTTP on port 8080 is an easy extension.

The Issuing CA's policy (`ca/issuing/openssl.cnf`) uses `copy_extensions = copy`: the CSR's SAN is copied, but the CA's profile wins for `basicConstraints`, `keyUsage` and EKU. Setting it to `copyall` would let a requester award itself `CA:TRUE`; the demo app's policy lab shows exactly that.

## The build, phase by phase

Each phase ended with a written proof. Configs and the ceremony log are the authority; the commands below are the essentials.

### Phase 0: Foundations

Learned the PKCS#11 model (module, slot, token, object, session, SO vs user PIN) and wired OpenSSL to a throwaway `scratch` token: init the token, generate a key inside it, load the provider, and read the key back through a URI.

*Proof:* `openssl list -providers` shows `pkcs11` active, and `openssl storeutl` finds the key with `Can't export and print private key data`.

*Lesson:* the error you see is often the **last fallback**, not the real failure. A bad PIN file made OpenSSL fall through to its file handler and complain about a file named `pkcs11:...`. Use the provider debug log (`PKCS11_PROVIDER_DEBUG`) and look for `CKR_` codes.

### Phase 1: Tokens and keys

Two tokens with strong random PINs, and a key pair generated inside each.

```bash
softhsm2-util --init-token --free --label root-ca --so-pin "$(cat secrets/root.so.pin)" --pin "$(cat secrets/root.user.pin)"
pkcs11-tool --module $P11 --token-label root-ca --login --pin "$(cat secrets/root.user.pin)" \
  --keypairgen --key-type EC:secp384r1 --usage-sign --label root-key --id 01
```

*Proof:* the private key shows `sensitive, always sensitive, never extractable`; an extraction attempt writes an empty file; the SO PIN is rejected for key use; sign-and-verify works.

*Deviation:* `--usage-sign` adds the sign flag but does not clear `decrypt` and `unwrap`. Harmless for ECDSA; documented in the ceremony log.

### Phase 2: Root certificate

A self-signed Root built from the profile in `ca/root/openssl.cnf`.

The provider hands OpenSSL the EC public key with the **full curve definition written out**, which is non-standard in a certificate (it must name the curve). The key in the token is fine. The fix: read the public key with `pkcs11-tool`, which names the curve, and sign through the HSM with `-force_pubkey`:

```bash
pkcs11-tool --module $P11 --token-label root-ca --login --pin "$(cat secrets/root.user.pin)" \
  --read-object --type pubkey --label root-key --output-file certs/root-pub.der
openssl pkey -pubin -inform DER -in certs/root-pub.der -out certs/root-pub.pem
openssl x509 -new -force_pubkey certs/root-pub.pem -subj "/O=PKI Lab/CN=PKI Lab Root CA" \
  -key "pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:$LAB/secrets/root.user.pin" \
  -days 3650 -sha384 -extfile ca/root/openssl.cnf -extensions v3_root_ca -out certs/root.crt
```

*Proof:* `ASN1 OID: secp384r1` with no `Field Type`; the key inside the certificate hashes the same as the token's public key; `openssl verify -CAfile certs/root.crt certs/root.crt` passes (which proves consistency, not trust); the SHA-256 fingerprint is logged two ways.

### Phase 3: Issuing CA

The Root signs the Issuing CA's certificate with `pathlen:0`.

`openssl req` has no `-force_pubkey`, so no CSR is used. The Root signs through `openssl x509 -new -force_pubkey ... -CA certs/root.crt -CAkey <root URI> -set_serial <random>`. Because this skips `openssl ca`, the Root's ledger entry was added by hand, and possession of the key was proven separately (a signature from the issuing token verified against the certificate).

*Proof:* `verify -show_chain` passes; the Authority Key Identifier equals the Root's Subject Key Identifier; a leaf under a sub-CA below the Issuing CA fails with `path length constraint exceeded`, so the constraint is enforced by validators.

### Phase 4: Server certificate and local TLS

The Issuing CA signs with `openssl ca` (which works with the HSM-held key), using a request made with a normal software key.

```bash
openssl genpkey -propquery "provider=default" -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out server/server.key
openssl req -new -key server/server.key -config conf/server-csr.cnf -out server/server.csr
source env.sh issuing
openssl ca -config ca/issuing/openssl.cnf -in server/server.csr -out certs/server.crt -batch -notext
cat certs/server.crt certs/issuing.crt > certs/fullchain.pem
OPENSSL_CONF=/dev/null openssl s_server -accept 8443 -cert certs/server.crt -key server/server.key \
  -cert_chain certs/issuing.crt -www
curl --cacert certs/root.crt https://localhost:8443/
```

The server sends the leaf and the Issuing CA, **not** the Root.

*Proof and failures:* the chain validates with purpose and hostname checks. We also saw: no trust configured (error 20), wrong hostname (SAN mismatch), missing intermediate (error 20/21, the opposite cause from the first), and a CSR asking for `CA:TRUE` being ignored under `copy` but honored under `copyall`.

### Phase 5: Revocation

```bash
openssl ca -config ca/issuing/openssl.cnf -revoke certs/revoked.crt -crl_reason keyCompromise
openssl ca -config ca/issuing/openssl.cnf -gencrl -out pub/issuing.crl
cat pub/issuing.crl pub/root.crl > pub/crls.pem
openssl verify -CAfile certs/root.crt -untrusted certs/issuing.crt -CRLfile pub/crls.pem -crl_check_all certs/revoked.crt
```

Revoking only edits the ledger (`index.txt`: `V` becomes `R`); validators learn nothing until a new CRL is signed **and** the client has it. The Root signs an empty CRL too, because `-crl_check_all` needs a CRL for every CA in the chain.

*Proof:* the revoked certificate fails with `error 23 certificate revoked`; the good certificate passes. Reproduced failure modes: no CRL (`error 3`; depth 0 means the Issuing CRL, depth 1 the Root CRL), expired CRL (`error 12`, which fails the **good** certificate too), and `-crl_check` (leaf only) vs `-crl_check_all` (whole chain).

### Phase 6: Backup, disaster, restore

A CA is more than its keys: the ledgers (`index.txt`, `crlnumber`) make revocation work. Scripts in `scripts/` cover the cycle (see [Operations](#operations)). The drill: baseline, encrypted backup, move the originals aside, restore into a fresh directory, verify.

*Proof:* `scripts/verify-restore.sh` passes 16 checks: token serials match the baseline; both restored public keys match the **original** certificates; the keys are still non-extractable; the restored keys sign and the signatures verify against the original certificates; the restored ledger produces a correct CRL; both new CRLs verify against the original chain; the revoked certificate is rejected and the good one validates; the restored Issuing CA issues a new certificate that validates.

*Lessons from our own drill:*
- The first restore failed (`CKR_PIN_INCORRECT`) because the PINs typed from the password manager were wrong, and later because each carried one **stray non-hex character**. The OpenSSL provider tolerated it while `pkcs11-tool` did not, so a half-passing result is possible. `restore.sh` now prints the byte count of each PIN entered (it must be 32).
- The **SO PIN can reset the user PIN and the keys survive**, so in SoftHSM the SO PIN is effectively as powerful as the user PIN.
- If both PINs are lost there is no way in; re-initialising a token destroys its keys.

### Phase 7: Demo app

`scripts/pki-demo.sh`, described [below](#the-demo-app).

## Operations

### Backup and restore

```bash
scripts/backup.sh                                  # stop anything using the tokens first
scripts/disaster.sh --yes                          # simulation: MOVES tokens and ledgers aside
scripts/undo-disaster.sh                           # puts the originals back
scripts/restore.sh backup/pki-backup-<ts>.tar.gpg restore-test    # prompts for the two user PINs
scripts/verify-restore.sh restore-test             # all 16 lines must PASS
scripts/negative-tests.sh backup/pki-backup-<ts>.tar.gpg restore-test
```

- The archive contains `tokens/`, `ca/`, `certs/`, `pub/`, `docs/`, `conf/`, `scripts/` and `env.sh`. It does **not** contain the PIN files or server keys.
- Keep the gpg passphrase and all four PINs (root user, root SO, issuing user, issuing SO) in a password manager, separate from the archive, and make sure each entry is exactly 32 characters.
- Keep at least one copy of the archive and its `.sha256` off the machine, and delete `restore-test/` when done.
- Full runbook: `docs/backup-restore.md`.

### Keeping the CRLs fresh

CRLs expire; an expired CRL makes **every** certificate from that CA fail with error 12.

```bash
source env.sh issuing
openssl ca -config ca/issuing/openssl.cnf -gencrl -out pub/issuing.crl
cat pub/issuing.crl pub/root.crl > pub/crls.pem
openssl crl -in pub/issuing.crl -noout -nextupdate
```

The Root's CRL uses `ca/root/openssl.cnf` and the Root token, which means a ceremony: use it deliberately and log it. Dates to watch (from the ceremony log): Issuing CRL expires 2027-01-07, server certificate 2027-03-08, Root CRL 2027-12-08, Issuing CA certificate 2031-12-07, Root certificate 2036-12-01. The demo app's Dashboard (`scripts/pki-demo.sh 2`) shows the current countdown.

### Issuing and revoking

```bash
source env.sh issuing
openssl ca -config ca/issuing/openssl.cnf -in <request>.csr -out certs/<name>.crt -batch -notext
openssl ca -config ca/issuing/openssl.cnf -revoke certs/<name>.crt -crl_reason keyCompromise
# then regenerate and republish the CRL
```

Every issuance or revocation updates `ca/issuing/db/index.txt`; commit it, and add a line to `docs/ceremony-log.md`.

## The demo app

`scripts/pki-demo.sh` is an interactive tour. Each step shows the **concept**, the **exact command**, the **result** and a **takeaway**, and can ask for your prediction first.

```bash
scripts/pki-demo.sh                 # menu
scripts/pki-demo.sh 6               # run one module and exit
scripts/pki-demo.sh --no-predict --no-pause --transcript
```

| Key | Module | Safe against the real lab? |
|---|---|---|
| 1 | Doctor: checks every layer and names the first broken one | read-only |
| 2 | Dashboard: expiry countdown, ledger counts, backup age | read-only |
| 3 | The HSM: tokens, attributes, failed extraction, SO vs user, the two key encodings | read-only (one step in the sandbox) |
| 4 | Certificates and chain: profiles, AKI/SKI, key-to-token binding, `pathlen:0` | read-only |
| 5 | TLS: serve, then break (no trust, wrong host, missing intermediate) | read-only |
| 6 | Revocation and CRLs: the ledger/CRL gap, errors 23, 3 and 12 | sandbox |
| 7 | Policy lab: `copy` vs `copyall` and the damage a rogue CA can do | sandbox |
| 8 | Backup, disaster, restore | sandbox |
| 9 | Credentials: stray PIN characters, SO reset | sandbox |
| t | Trace: one signature as PKCS#11 calls | read-only |

Modules 6 to 9 change state, so they run in a throwaway copy of the lab in a temp directory, deleted afterwards. Your real tokens, ledgers and CRLs are not touched. `--transcript` saves a markdown record of a session in `demo-transcripts/`. The demo ignores your shell's `OPENSSL_CONF` and `SOFTHSM2_CONF` and selects its own per command.

## Known quirks and deviations

| Quirk | Cause (as far as we know) | How it is handled |
|---|---|---|
| Provider exports EC public keys with explicit curve parameters | Behavior of the provider's export path; the key in the token is a named curve | Certificates are built from the `pkcs11-tool` public key with `-force_pubkey` |
| Every OpenSSL command that uses the provider ends with a segfault, exit code 139 | Crash in SoftHSM's `C_CloseSession` during OpenSSL's exit cleanup (seen in a backtrace); all work and file writes finish first | Judge a step by its output (does the file exist and parse?). `lib.sh` `ossl` and the scripts treat 139 as success |
| Private keys keep extra usage flags (`decrypt`, `unwrap`) | `pkcs11-tool --usage-sign` adds flags but does not clear defaults | Harmless for ECDSA; documented |
| The Issuing certificate has no CSR (no proof of possession at issuance) | `openssl req` has no `-force_pubkey` | Possession proven by an HSM signature verified against the certificate; Root ledger entry added by hand |
| PINs appear briefly on command lines | `softhsm2-util` and `pkcs11-tool` take PINs as arguments | Accepted on a single-user lab machine; never on a shared host |
| The extra `rdrand` engine errors seen early on | Noise on OpenSSL's error path when the provider failed to open a key | Disappeared once the real fault (PIN file) was fixed |

## Troubleshooting

| Symptom | Likely cause and next step |
|---|---|
| `Couldn't open file or uri pkcs11:...` / `calling stat(pkcs11:...)` | The provider failed and OpenSSL fell back to files. Check `OPENSSL_CONF`, the PIN file (right value, 32 bytes), then run with `PKCS11_PROVIDER_DEBUG="file:$LAB/p11prov.log,level:2"` and `grep -nE 'CKR_|rror' p11prov.log` |
| `No slot with token named "root-ca" found` | Wrong `SOFTHSM2_CONF` (source `env.sh <ca>` again) or the token files are gone |
| `CKR_PIN_INCORRECT` | Wrong PIN, or stray characters in a pasted one (`wc -c` should say 32). Avoid repeated guesses: failed attempts can lock a token |
| `Field Type` / explicit parameters in a certificate | The provider key export; rebuild the certificate with `-force_pubkey` from the `pkcs11-tool` public key |
| `error 20 unable to get local issuer certificate` | Either the **Root is untrusted** (client) or the **intermediate is missing** (server). Check which certificates the server sent: `openssl s_client -showcerts` |
| `error 21 unable to verify the first certificate` | The same family: the leaf's issuer was not sent or found |
| `error 23 certificate revoked` | The certificate is on a CRL |
| `error 3 unable to get certificate CRL` | No CRL for that CA. The depth tells you whose: 0 is the Issuing CRL, 1 is the Root CRL |
| `error 12 CRL has expired` | Regenerate and republish the CRL |
| `error 25 path length constraint exceeded` | A CA below a `pathlen:0` CA (or beyond the Root's `pathlen:1`) |
| curl exit 60 | A certificate verification failure; read the message after it |
| Everything fails right after opening a new terminal | You forgot `source env.sh <ca>` |

## What this lab is not

- **SoftHSM is not a hardware HSM.** Keys are encrypted files unlocked by a PIN, with no tamper resistance, no audit log and no dual control. In SoftHSM the SO PIN is as powerful as the user PIN. Real HSMs usually cannot be backed up by copying files; they use wrapped-key export or paired devices.
- **"Offline Root" is a convention here.** The Root token sits on the same disk as everything else.
- **PIN files on disk** are convenient and weaker than a prompt-per-use workflow.
- **No OCSP**, no OCSP stapling, and the CRL/AIA URLs are not served.
- **No name constraints** on the Issuing CA, so it could issue for any name.
- **No domain validation.** `copy_extensions = copy` copies the requested SAN as written; a real CA must verify that the requester controls those names.
- **No policy documents** (CP/CPS), no Certificate Transparency, no HSM-held server keys.

## Reference values

From `docs/ceremony-log.md`:

| Item | Value |
|---|---|
| Root certificate SHA-256 | `14:DF:53:29:28:CA:AB:87:2E:7F:1D:9E:85:EE:B6:53:15:04:28:6F:F2:B9:34:15:0A:30:AB:51:D3:56:5B:66` |
| Root SKI (= Issuing AKI) | `B4:79:E9:CC:2B:19:EF:6B:05:6E:18:8A:FA:CE:93:0F:54:1F:EB:EE` |
| Issuing CA serial | `51CD9F84D7494AAD65EDED0E18A9BC64` |
| `root-ca` token serial | `e6a4c0beccd7d15e` |
| `issuing-ca` token serial | `bf99da12350f4397` |
| Root public key SHA-256 (DER) | `3298292acad62bd9b07aac105c04c06956c46b807439277dd6772ab58f529850` |
| Issuing public key SHA-256 (DER) | `15763ab48b2553ab66ce30f29b2fed62ed23797caef0660c6f88dc682e29e8e6` |

Error cheat sheet: **23** revoked, **3** no CRL, **12** CRL expired, **20** issuer not found, **21** first certificate unverifiable, **25** path length exceeded.

## Ideas for extending it

- Serve `pub/` over HTTP on port 8080 so `-crl_download` and AIA fetching work.
- **OCSP** with a delegated responder, plus stapling in nginx.
- **Name constraints** on the Issuing CA.
- An **ACME** flow: run step-ca with its intermediate in SoftHSM, or test ACME clients against Pebble (an ACME test server, not an HSM-backed CA).
- Client certificates and **mutual TLS**.
- A server key held in the HSM.
- Compare with **EJBCA** configured with the same hierarchy.
- A post-quantum root: OpenSSL 3.5 includes ML-DSA, and recent SoftHSM builds can support it (verify before relying on it).
- Dual-control credential handling (split PINs between two people).

## References

- *OpenSSL Cookbook* (Feisty Duck): <https://www.feistyduck.com/library/openssl-cookbook/online/>
- Jamie Nguyen, *OpenSSL Certificate Authority*: <https://jamielinux.com/docs/openssl-certificate-authority/> (the structural model; its 2015 key handling and defaults were replaced here with HSM-held keys and modern settings)
- OASIS PKCS #11 v3.1: <https://docs.oasis-open.org/pkcs11/pkcs11-spec/v3.1/pkcs11-spec-v3.1.html>
- SoftHSMv2: <https://github.com/softhsm/SoftHSMv2>
- pkcs11-provider: <https://github.com/latchset/pkcs11-provider>
- Pebble: <https://github.com/letsencrypt/pebble>, step-ca: <https://github.com/smallstep/certificates>, EJBCA CE: <https://github.com/Keyfactor/ejbca-ce> (reviewed as comparison points; not used in the build)
