#!/usr/bin/env bash
# Prove a restored tree is the same CA.  Usage: scripts/verify-restore.sh RESTORED_DIR
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(realpath "${1:?usage: verify-restore.sh RESTORED_DIR}")
. "$HERE/scripts/lib.sh"
cd "$T"
LOG="$T/verify.log"; : > "$LOG"
pass=0; fail=0
ok()  { echo "PASS  $*"; pass=$((pass+1)); }
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
base() { awk -v k="$1" -v n="$2" '$1==k && $2==n {print $3}' docs/baseline.txt; }
orig() { if [ "$HERE" != "$T" ] && [ -f "$HERE/certs/$1" ]; then echo "$HERE/certs/$1"; else echo "$T/certs/$1"; fi; }

# 1. tokens, keys, signing
for t in root issuing; do
  . ./env.sh "$t" >/dev/null
  label=$t-ca; pin="secrets/$t.user.pin"
  want=$(base token "$label"); got=$(tokens | awk -v l="$label" '$1==l {print $2}')
  if [ -n "$got" ] && [ "$got" = "$want" ]; then ok "token $label restored, serial $got"; else bad "token $label serial: want '$want' got '$got'"; fi

  h=$(tokpub "$label" "$t-key" "$pin")
  if [ "$h" = "$(base certpub "$t.crt")" ]; then ok "$t-key public key matches the original $t.crt"; else bad "$t-key public key differs from $t.crt"; fi

  n=$(pkcs11-tool --module "$P11" --token-label "$label" --login --pin "$(cat "$pin")" --list-objects 2>/dev/null | grep -c 'never extractable' || true)
  if [ "$n" -ge 1 ]; then ok "$t-key is still non-extractable"; else bad "$t-key extractability not confirmed"; fi

  if cmp -s "$(orig $t.crt)" "certs/$t.crt"; then ok "certs/$t.crt identical to the original"; else bad "certs/$t.crt differs from the original"; fi

  msg=$(mktemp); echo "restore proof $(date -u)" > "$msg"
  key="pkcs11:token=$label;object=$t-key;type=private?pin-source=file:$T/secrets/$t.user.pin"
  ossl openssl dgst -sha384 -sign "$key" -out "$msg.sig" "$msg" >>"$LOG" 2>&1
  openssl x509 -in "$(orig $t.crt)" -noout -pubkey > "$msg.pub"
  if openssl dgst -sha384 -verify "$msg.pub" -signature "$msg.sig" "$msg" 2>&1 | grep -q 'Verified OK'; then
    ok "restored $t key signs; signature verifies against the ORIGINAL $t.crt"
  else bad "restored $t key signature did not verify"; fi
  rm -f "$msg" "$msg.sig" "$msg.pub"
done

rc=$(orig root.crt); ic=$(orig issuing.crt)

# 2. new CRLs from the restored CAs, validated against the original certificates
. ./env.sh issuing >/dev/null
ossl openssl ca -config ca/issuing/openssl.cnf -gencrl -out pub/issuing-restored.crl >>"$LOG" 2>&1
n=$(openssl crl -in pub/issuing-restored.crl -noout -text 2>>"$LOG" | grep -c 'Serial Number:' || true)
r=$(grep -c '^R' ca/issuing/db/index.txt || true)
if [ "$n" = "$r" ] && [ "$n" -ge 1 ]; then ok "restored Issuing ledger produced a CRL with $n revoked entries"; else bad "Issuing CRL has $n entries, ledger has $r"; fi
if openssl crl -in pub/issuing-restored.crl -CAfile "$ic" -noout -verify 2>&1 | grep -q 'verify OK'; then ok "Issuing CRL verifies against the original issuing.crt"; else bad "Issuing CRL signature check failed"; fi

. ./env.sh root >/dev/null
ossl openssl ca -config ca/root/openssl.cnf -gencrl -out pub/root-restored.crl >>"$LOG" 2>&1
if openssl crl -in pub/root-restored.crl -CAfile "$rc" -noout -verify 2>&1 | grep -q 'verify OK'; then ok "Root CRL verifies against the original root.crt"; else bad "Root CRL signature check failed"; fi

# 3. validation with the new CRLs
cat pub/issuing-restored.crl pub/root-restored.crl > pub/crls-restored.pem
chk() { openssl verify -CAfile "$rc" -untrusted "$ic" -CRLfile pub/crls-restored.pem -crl_check_all "$@" 2>&1; }
if chk certs/server.crt | grep -q ': OK'; then ok "good certificate validates"; else bad "good certificate did not validate"; fi
if chk certs/revoked.crt | grep -q 'certificate revoked'; then ok "revoked certificate rejected"; else bad "revoked certificate was not rejected"; fi

# 4. the restored Issuing CA can still issue
. ./env.sh issuing >/dev/null
tmp=$(mktemp -d)
openssl genpkey -propquery "provider=default" -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$tmp/k.pem" >>"$LOG" 2>&1
openssl req -new -key "$tmp/k.pem" -config conf/server-csr.cnf -subj "/O=PKI Lab/CN=restore-test.localhost" -out "$tmp/r.csr" >>"$LOG" 2>&1
ossl openssl ca -config ca/issuing/openssl.cnf -in "$tmp/r.csr" -out certs/restore-test.crt -batch -notext >>"$LOG" 2>&1
if chk certs/restore-test.crt | grep -q ': OK'; then ok "restored Issuing CA issued a new certificate that validates"; else bad "new certificate from the restored CA did not validate"; fi
rm -rf "$tmp"

echo; echo "$pass passed, $fail failed (details in $LOG)"
[ "$fail" -eq 0 ]
