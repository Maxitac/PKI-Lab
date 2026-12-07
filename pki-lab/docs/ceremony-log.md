## 2026-12-04: Root CA certificate
- Token: root-ca, key label root-key (EC P-384, generated in token, non-extractable)
- Subject: O=PKI Lab, CN=PKI Lab Root CA
- Validity: 10 years, pathlen:1, keyCertSign + cRLSign
- SHA-256 fingerprint: <paste>
- Note: the cert was built with the public key read from the token via pkcs11-tool,
  because the provider exports the key with explicit EC parameters (non-standard).
