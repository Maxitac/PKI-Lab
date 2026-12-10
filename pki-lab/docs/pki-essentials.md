# PKI Essentials: what the lab taught

**The big idea:** trust in a PKI rests on a few private keys nobody can copy, plus a chain of signed statements that lets everyone else rely on them. The rest is plumbing: protecting those keys, limiting what they may do, and taking trust back when something goes wrong.

## Ten concepts

1. **An HSM lets you use a key without possessing it.** The key is born inside the token, sensitive and non-extractable; every use is a request ("sign this") and only the signature returns. An extraction attempt yields an empty file.

2. **PKCS#11 works in layers.** `openssl` → provider → module → token → key. Each layer has its own config, and the **first broken layer is the real problem**; the error you see is often just the last fallback.

3. **Two roles, two PINs.** The user PIN uses keys; the SO PIN administers the token. In SoftHSM the SO can reset the user PIN with keys intact, so guard both equally. Lose both and the keys are gone.

4. **A certificate binds a key to a name and limits what it may do.** `basicConstraints`, `keyUsage` and `extendedKeyUsage` are the safety rails; mark them `critical` so validators that don't understand them must refuse.

5. **A self-signed root proves nothing alone.** Trust is installed on the client on purpose, so trust a root narrowly (`--cacert`) rather than system-wide.

6. **Two tiers contain damage.** The Root signs one certificate and goes quiet. The Issuing CA works daily, with `pathlen:0` so it cannot create more CAs. If it is compromised, replace it; the Root survives.

7. **A CA must never trust the request.** A CSR is a wish list; the CA's profile decides the certificate. Under `copyall`, a requester could get `CA:TRUE`. `pathlen:0` limited the harm, but the policy was still the flaw.

8. **TLS validation asks two questions:** does the chain reach a trusted root, and does the name appear in the SAN? Servers send leaf + intermediate, never the root. A missing intermediate and an untrusted root give the same error for opposite reasons.

9. **Revocation has a gap and an expiry.** Revoking edits only the ledger; clients learn when a new CRL is signed and fetched, and a validator without a CRL fails closed. An **expired CRL breaks every good certificate** the CA issued. Short-lived certificates (90 days here) shrink the gap.

10. **A CA is keys + ledger + credentials, and a backup is unproven until restored.** Without ledgers a restored CA forgets its revocations; without PINs and the passphrase the keys are unreachable. Restore using credentials *from your password manager*: our drill found a stray character in every pasted PIN.

## Errors worth memorizing

| Error | Meaning | Usual cause |
|---|---|---|
| 20 / 21 | Issuer not found | Root untrusted, or intermediate not sent |
| 23 | Revoked | Certificate is on a CRL |
| 3 | No CRL | Depth 0 = Issuing CRL, depth 1 = Root CRL |
| 12 | CRL expired | CA stopped publishing |
| 25 | Path length exceeded | A CA below a `pathlen:0` CA |

## Habits to keep

- **Verify, don't assume:** match the certificate's key to the token's, sign and verify, and read output rather than exit codes (ours crashed harmlessly with 139 at shutdown).
- **Log every ceremony** and keep secrets out of version control.
- **Know the limits:** SoftHSM is software and the "offline" Root is a convention; real deployments add dual control, audit logs, OCSP, name constraints and policy documents.
