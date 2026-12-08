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
