#!/usr/bin/env bash
# pki-demo.sh - interactive tour of the PKI lab (SoftHSM + OpenSSL pkcs11 provider)
#
# Install:  put this file in pki-lab/scripts/ and run  chmod +x scripts/pki-demo.sh
# Usage:    scripts/pki-demo.sh [--no-predict] [--no-pause] [--transcript] [MODULE]
#           MODULE is a menu key (1-9, t) to run one module and exit.
#
# Safety: modules 1-5 and t only READ your real lab. Modules 6-9 change state, so
# they run in a throwaway sandbox copy that is deleted afterwards.
set -u

LABDIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ORIG_OPENSSL_CONF=${OPENSSL_CONF:-}
ORIG_SOFTHSM2_CONF=${SOFTHSM2_CONF:-}
# The demo picks its own config per command, so ignore whatever the shell had.
export OPENSSL_CONF=/dev/null
unset SOFTHSM2_CONF

PREDICT=1; PAUSE=1; TRANSCRIPT=0; TFILE=""
RUN_MAX=${RUN_MAX:-40}
RUNENV=""; SHOWCMD=""; RUNBASE=""
SBX=""; SRV_PID=""; PORT=0; SRVLOG=""
ONE_MODULE=""

while [ $# -gt 0 ]; do
  case $1 in
    --no-predict) PREDICT=0 ;;
    --no-pause)   PAUSE=0 ;;
    --transcript) TRANSCRIPT=1 ;;
    -h|--help)    sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)            ONE_MODULE=$1 ;;
  esac
  shift
done
[ -t 0 ] || { PREDICT=0; PAUSE=0; }

# ---------------------------------------------------------------- colours
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && command -v tput >/dev/null 2>&1; then
  C_OFF=$(tput sgr0); C_B=$(tput bold); C_R=$(tput setaf 1); C_G=$(tput setaf 2)
  C_Y=$(tput setaf 3); C_C=$(tput setaf 6); C_D=$(tput dim 2>/dev/null || true)
else
  C_OFF=""; C_B=""; C_R=""; C_G=""; C_Y=""; C_C=""; C_D=""
fi

# ---------------------------------------------------------------- helpers
log() { [ "$TRANSCRIPT" = 1 ] && [ -n "$TFILE" ] && printf '%s\n' "$*" >>"$TFILE"; return 0; }

title() { printf '\n%s== %s ==%s\n' "$C_B$C_C" "$*" "$C_OFF"; log ""; log "## $*"; }
step()  { printf '\n%s> %s%s\n' "$C_B" "$*" "$C_OFF"; log ""; log "### $*"; }
say()   { printf '%s\n' "$*" | fold -s -w 76 | sed 's/^/  /'; log "$*"; }
concept() { printf '%s\n' "Concept: $*" | fold -s -w 76 | sed "1s/^/  ${C_Y}/;1s/\$/${C_OFF}/;2,\$s/^/  /"; log "_Concept:_ $*"; }
takeaway() {
  printf '%s\n' "$*" | fold -s -w 72 | sed "1s/^/  ${C_G}=> /;2,\$s/^/     /;\$s/\$/${C_OFF}/"
  log "**Takeaway:** $*"
}
good() { printf '  %s[ OK ]%s %s\n' "$C_G" "$C_OFF" "$*"; log "- OK: $*"; }
bad()  { printf '  %s[FAIL]%s %s\n' "$C_R" "$C_OFF" "$*"; log "- FAIL: $*"; FAILS=$((${FAILS:-0}+1)); }
warn() { printf '  %s[WARN]%s %s\n' "$C_Y" "$C_OFF" "$*"; log "- WARN: $*"; }

pause() { [ "$PAUSE" = 1 ] && [ -t 0 ] && { read -r -p "  [Enter to continue] " _ || true; }; return 0; }

predict() {
  [ "$PREDICT" = 1 ] && [ -t 0 ] || return 0
  printf '\n  %s? %s%s\n' "$C_Y$C_B" "$*" "$C_OFF"
  local g=""
  read -r -p "    your guess (Enter to skip): " g || true
  [ -n "$g" ] && log "_Guess:_ $g"
  return 0
}

# run 'command'  - show it, run it in the lab (or sandbox), show the output.
# @PORT@ in a command is replaced by the demo server's port.
# Exit code 139 is the known SoftHSM crash at shutdown: the work is done, so it is ignored.
run() {
  local cmd=$1 shown base tmp rc n
  base=${RUNBASE:-$LABDIR}
  cmd=${cmd//@PORT@/${PORT:-0}}
  shown=${SHOWCMD:-$cmd}
  shown=${shown//@PORT@/${PORT:-0}}
  tmp=$(mktemp)
  printf '%s' "$C_C"
  printf '%s\n' "${RUNENV:+[$RUNENV] }$shown" | awk 'NR==1{print "  $ " $0; next}{print "    " $0}'
  printf '%s' "$C_OFF"
  if [ -n "$RUNENV" ]; then
    ( cd "$base" && . ./env.sh "$RUNENV" >/dev/null && eval "$cmd" ) >"$tmp" 2>&1
  else
    ( cd "$base" && eval "$cmd" ) >"$tmp" 2>&1
  fi
  rc=$?
  grep -viE 'segmentation fault|core dumped' "$tmp" >"$tmp.f"
  n=$(wc -l <"$tmp.f")
  if [ "$n" -eq 0 ]; then printf '    (no output)\n'; else head -n "$RUN_MAX" "$tmp.f" | sed 's/^/    /'; fi
  [ "$n" -gt "$RUN_MAX" ] && printf '    ... (%d more lines)\n' $((n - RUN_MAX))
  if grep -qE 'command not found|Could not open file or uri|Could not find private key|No slot with token|unregistered scheme|Unable to load|error while loading|No such file or directory' "$tmp.f"; then
    printf '    %s[!] this step did not run cleanly: run Doctor (menu 1); the takeaway below may not apply%s\n' "$C_R" "$C_OFF"
  fi
  if [ "$rc" -eq 139 ]; then printf '    %s(exit 139: SoftHSM crash at shutdown, ignored)%s\n' "$C_D" "$C_OFF"; rc=0
  elif [ "$rc" -ne 0 ]; then printf '    %s(exit code %d)%s\n' "$C_D" "$rc" "$C_OFF"; fi
  if [ "$TRANSCRIPT" = 1 ] && [ -n "$TFILE" ]; then
    { printf '\n```\n$ %s\n' "${RUNENV:+[$RUNENV] }$shown"; cat "$tmp.f"; printf '```\n'; } >>"$TFILE"
  fi
  rm -f "$tmp" "$tmp.f"
  return "$rc"
}
runin()   { RUNENV=$1; run "$2"; local rc=$?; RUNENV=""; return $rc; }          # runin ENV 'cmd'
runshow() { SHOWCMD=$1; run "$2"; local rc=$?; SHOWCMD=""; return $rc; }        # runshow 'shown' 'cmd'
runshowin() { RUNENV=$1; SHOWCMD=$2; run "$3"; local rc=$?; RUNENV=""; SHOWCMD=""; return $rc; }

# quiet helper for checks: envq ENV 'cmd'
envq() { ( cd "$LABDIR" && . ./env.sh "$1" >/dev/null && eval "$2" ) 2>/dev/null; }

# ---------------------------------------------------------------- lab helpers
[ -f "$LABDIR/scripts/lib.sh" ] && . "$LABDIR/scripts/lib.sh"

prov_status() { openssl list -providers 2>/dev/null | awk '/pkcs11/{f=1} f&&/status:/{print $2; exit}'; }

port_open() {
  if command -v ss >/dev/null 2>&1; then
    ss -ltn 2>/dev/null | awk -v p=":$1" '$4 ~ (p "$") {f=1} END{exit !f}'
  else
    ( exec 3<>"/dev/tcp/127.0.0.1/$1" ) 2>/dev/null
  fi
}
free_port() { local p; for p in $(seq 8443 8480); do port_open "$p" || { echo "$p"; return 0; }; done; return 1; }

stop_server() {
  if [ -n "$SRV_PID" ]; then kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; fi
  SRV_PID=""
}
start_server() {   # start_server [nochain]
  stop_server
  [ -f "$LABDIR/server/server.key" ] && [ -f "$LABDIR/certs/server.crt" ] || { bad "server/server.key or certs/server.crt missing"; return 1; }
  PORT=$(free_port) || { bad "no free port in 8443-8480"; return 1; }
  SRVLOG=$(mktemp)
  local chain=(-cert_chain certs/issuing.crt)
  [ "${1:-}" = nochain ] && chain=()
  ( cd "$LABDIR" && OPENSSL_CONF=/dev/null exec openssl s_server -accept "$PORT" \
      -cert certs/server.crt -key server/server.key ${chain[@]+"${chain[@]}"} -www ) >"$SRVLOG" 2>&1 &
  SRV_PID=$!
  local i
  for i in $(seq 1 60); do port_open "$PORT" && return 0; sleep 0.1; done
  bad "the server did not start (log: $SRVLOG)"; return 1
}

# ---------------------------------------------------------------- sandbox
tokens_busy() { pgrep -x 'pkcs11-tool|softhsm2-util' >/dev/null 2>&1; }

sandbox_up() {
  [ -n "$SBX" ] && [ -d "$SBX" ] && return 0
  stop_server
  if tokens_busy; then bad "something else is using the tokens; close it and retry"; return 1; fi
  SBX=$(mktemp -d "${TMPDIR:-/tmp}/pki-demo-sbx.XXXXXX") || return 1
  chmod 700 "$SBX"
  say "Creating a throwaway sandbox copy of the lab in $SBX ..."
  local d
  for d in tokens ca certs pub conf scripts secrets docs env.sh; do
    [ -e "$LABDIR/$d" ] && cp -a "$LABDIR/$d" "$SBX/"
  done
  local t
  for t in root issuing; do
    [ -f "$SBX/conf/$t.softhsm2.conf" ] &&
      sed -i "s#^directories.tokendir.*#directories.tokendir = $SBX/tokens/$t#" "$SBX/conf/$t.softhsm2.conf"
  done
  cat > "$SBX/demo-lib.sh" <<'LIBEOF'
# helpers for the sandbox demos (sourced by commands, not run directly)
rnd() { echo 0x$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n'); }
newkey() { ( umask 077; openssl genpkey -propquery "provider=default" -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1" ); }
mkcert() {   # mkcert NAME -> demo/NAME.{key,cnf,csr}: an ordinary server request
  mkdir -p demo; newkey "demo/$1.key"
  printf '[req]\ndistinguished_name=dn\nprompt=no\nstring_mask=utf8only\ndefault_md=sha256\nreq_extensions=v3_req\n[dn]\nO=PKI Lab\nCN=%s\n[v3_req]\nsubjectAltName=DNS:%s\n' "$1" "$1" > "demo/$1.cnf"
  openssl req -new -key "demo/$1.key" -config "demo/$1.cnf" -out "demo/$1.csr"
}
mkevil() {   # mkevil NAME -> same, but the request asks to be a CA
  mkdir -p demo; newkey "demo/$1.key"
  printf '[req]\ndistinguished_name=dn\nprompt=no\nstring_mask=utf8only\ndefault_md=sha256\nreq_extensions=v3_req\n[dn]\nO=PKI Lab\nCN=%s\n[v3_req]\nbasicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\nsubjectAltName=DNS:%s\n' "$1" "$1" > "demo/$1.cnf"
  openssl req -new -key "demo/$1.key" -config "demo/$1.cnf" -out "demo/$1.csr"
}
chk() { openssl verify -CAfile certs/root.crt -untrusted certs/issuing.crt -CRLfile pub/crls.pem -crl_check_all "$@"; }
LIBEOF
  if ( cd "$SBX" && . ./env.sh root >/dev/null && softhsm2-util --show-slots 2>/dev/null | grep -q 'root-ca' ); then
    good "sandbox ready: your real tokens and ledgers are not touched"
    return 0
  fi
  bad "the sandbox copy could not see the root-ca token"
  sandbox_down
  return 1
}
sandbox_down() {
  case $SBX in */pki-demo-sbx.*) rm -rf "$SBX" ;; esac
  SBX=""; RUNBASE=""
}
on_sandbox() { sandbox_up || return 1; RUNBASE=$SBX; }
on_real()    { RUNBASE=""; }

cleanup() { stop_server; sandbox_down; [ -n "$SRVLOG" ] && rm -f "$SRVLOG"; }
trap cleanup EXIT
trap 'echo; exit 130' INT TERM

# ================================================================ MODULE 1: Doctor
m_doctor() {
  title "Doctor: is every layer of the chain wired up?"
  concept "Everything we built rests on a chain: OpenSSL -> pkcs11 provider -> SoftHSM module -> token. When something fails, the FIRST broken layer is the real problem; later failures usually follow from it."
  FAILS=0
  step "Layer 0: your shell's environment"
  say "OPENSSL_CONF in your shell:   ${ORIG_OPENSSL_CONF:-<unset>}"
  say "SOFTHSM2_CONF in your shell:  ${ORIG_SOFTHSM2_CONF:-<unset>}"
  say "The demo ignores these and selects its own per command (that is what 'source env.sh root' does for you)."

  step "Layer 1: tools"
  local t
  for t in openssl softhsm2-util pkcs11-tool gpg curl tar sha256sum awk; do
    if command -v "$t" >/dev/null 2>&1; then good "$t found"; else bad "$t not found"; fi
  done
  [ "${BASH_VERSINFO[0]}" -ge 4 ] && good "bash ${BASH_VERSION%%(*}" || bad "bash 4+ needed"

  step "Layer 2: OpenSSL and the provider"
  local ver mdir
  ver=$(openssl version 2>/dev/null | awk '{print $2}')
  if [ "${ver%%.*}" -ge 3 ] 2>/dev/null; then good "OpenSSL $ver (3.x needed for providers)"; else bad "OpenSSL 3.x needed, found '${ver:-none}'"; fi
  mdir=$(openssl version -m 2>/dev/null | cut -d'"' -f2)
  if [ -f "$mdir/pkcs11.so" ]; then good "provider plugin present: $mdir/pkcs11.so"; else bad "pkcs11.so not found in '${mdir:-?}'"; fi
  if [ "$(envq root prov_status)" = active ]; then good "provider loads and is active under the lab config"; else bad "provider is NOT active under ca/root/openssl.cnf"; fi

  step "Layer 3: the SoftHSM module"
  local p11; p11=$(envq root 'echo "$P11"')
  if [ -n "$p11" ] && [ -f "$p11" ]; then good "libsofthsm2 found: $p11"; else bad "libsofthsm2 not found (P11='${p11:-unset}')"; fi

  step "Layer 4: tokens, keys and PIN files"
  local c
  for c in root issuing; do
    if envq "$c" tokens | awk '{print $1}' | grep -qx "$c-ca"; then good "token $c-ca visible"; else bad "token $c-ca NOT visible"; fi
    if [ "$(stat -c %a "$LABDIR/secrets/$c.user.pin" 2>/dev/null)" = 600 ] && [ "$(wc -c <"$LABDIR/secrets/$c.user.pin" 2>/dev/null)" -eq 32 ]; then
      good "secrets/$c.user.pin is 32 bytes, mode 600"
    else bad "secrets/$c.user.pin is missing, not mode 600, or not 32 bytes"; fi
    if envq "$c" 'pkcs11-tool --module "$P11" --token-label '"$c"'-ca --login --pin "$(cat secrets/'"$c"'.user.pin)" --list-objects' | grep -q "label: *$c-key"; then
      good "$c-key exists and the PIN unlocks it"
    else bad "could not log in and find $c-key"; fi
  done

  step "Layer 5: the PKI itself"
  local f
  for f in certs/root.crt certs/issuing.crt certs/server.crt pub/root.crl pub/issuing.crl ca/root/db/index.txt ca/issuing/db/index.txt; do
    if [ -s "$LABDIR/$f" ] || [ "${f%index.txt}" != "$f" ] && [ -f "$LABDIR/$f" ]; then good "$f"; else bad "$f missing or empty"; fi
  done
  if ( cd "$LABDIR" && openssl verify -CAfile certs/root.crt -untrusted certs/issuing.crt certs/server.crt >/dev/null 2>&1 ); then
    good "server.crt validates up to the Root"
  else bad "server.crt does not validate (expired? missing file?)"; fi

  echo
  if [ "$FAILS" -eq 0 ]; then takeaway "Every layer is healthy."; else
    takeaway "$FAILS check(s) failed. Fix the first [FAIL] above and rerun: later ones often follow from it."; fi
  pause
}

# ================================================================ MODULE 2: Dashboard
badge() {  # epoch
  local now d; now=$(date +%s); d=$(( ($1 - now) / 86400 ))
  if   [ "$1" -le "$now" ]; then printf '%sEXPIRED%s' "$C_R" "$C_OFF"
  elif [ "$d" -le 7 ];      then printf '%sURGENT%s'  "$C_R" "$C_OFF"
  elif [ "$d" -le 30 ];     then printf '%ssoon%s'    "$C_Y" "$C_OFF"
  else                           printf '%sok%s'      "$C_G" "$C_OFF"; fi
}
dash_row() {  # label epoch
  if [ -z "$2" ]; then printf '  %-24s %s\n' "$1" "${C_R}missing or unreadable${C_OFF}"; return; fi
  local d=$(( ($2 - $(date +%s)) / 86400 ))
  printf '  %-24s %-12s %6s days   %s\n' "$1" "$(date -d @"$2" +%Y-%m-%d)" "$d" "$(badge "$2")"
}
cert_end() { local s; s=$(openssl x509 -in "$1" -noout -enddate 2>/dev/null | cut -d= -f2); [ -n "$s" ] && date -d "$s" +%s 2>/dev/null; }
crl_next() { local s; s=$(openssl crl -in "$1" -noout -nextupdate 2>/dev/null | cut -d= -f2); [ -n "$s" ] && date -d "$s" +%s 2>/dev/null; }
ledger()   { awk -F'\t' '$1=="V"{v++} $1=="R"{r++} END{printf "valid=%d revoked=%d", v, r}' "$1" 2>/dev/null; }

m_dashboard() {
  title "Dashboard: what expires, and when?"
  concept "Certificates and CRLs both expire. A CA that forgets to republish its CRL makes every certificate it issued fail validation (error 12), even good ones."
  say "Read-only: nothing here changes your lab.  Today is $(date +%Y-%m-%d)."
  echo
  printf '  %-24s %-12s %11s   %s\n' "ITEM" "EXPIRES" "REMAINING" "STATUS"
  dash_row "Root CA certificate"    "$(cert_end "$LABDIR/certs/root.crt")"
  dash_row "Issuing CA certificate" "$(cert_end "$LABDIR/certs/issuing.crt")"
  dash_row "Server certificate"     "$(cert_end "$LABDIR/certs/server.crt")"
  dash_row "Root CRL"               "$(crl_next "$LABDIR/pub/root.crl")"
  dash_row "Issuing CRL"            "$(crl_next "$LABDIR/pub/issuing.crl")"
  echo
  say "Ledgers (what each CA believes it has issued):"
  printf '    root:     %s\n' "$(ledger "$LABDIR/ca/root/db/index.txt")"
  printf '    issuing:  %s\n' "$(ledger "$LABDIR/ca/issuing/db/index.txt")"
  echo
  local nb; nb=$(ls -1t "$LABDIR"/backup/pki-backup-*.tar.gpg 2>/dev/null | head -n 1)
  if [ -n "$nb" ]; then
    local age=$(( ($(date +%s) - $(stat -c %Y "$nb")) / 86400 ))
    if [ "$age" -le 30 ]; then good "newest backup: $(basename "$nb") ($age days old)"; else warn "newest backup is $age days old: $(basename "$nb")"; fi
  else warn "no backup found in backup/"; fi
  echo
  takeaway "Anything marked 'soon' or 'URGENT' needs action: a CRL needs 'openssl ca -gencrl' and republishing; a certificate needs reissuing."
  pause
}

# ================================================================ MODULE 3: The HSM
m_hsm() {
  title "The HSM: tokens, keys and what the token refuses to do"
  concept "A token is a locked box. The key is created inside it and every use goes through the SoftHSM module. You can ask the box to sign, but you cannot take the key out."

  step "1. Which tokens exist? (by label and serial, not slot number)"
  runin root 'softhsm2-util --show-slots | grep -E "Slot [0-9]+\$|Serial number|Label"'
  takeaway "Slot IDs are not stable (ours is a large number). Tokens are addressed by label or serial, and each CA has its own token."
  pause

  step "2. What is the private key allowed to do?"
  predict "Which line in the output tells you the key cannot be copied out of the token?"
  runin root 'pkcs11-tool --module "$P11" --token-label root-ca --login --pin "$(cat secrets/root.user.pin)" --list-objects | grep -E "Object|label|Usage|Access"'
  takeaway "'sensitive, always sensitive, never extractable' is the property that makes it an HSM key. (Our keys also carry extra usage flags, which is harmless for ECDSA.)"
  pause

  step "3. Try to extract it anyway"
  predict "Will openssl write the private key to the file? What will the file contain?"
  runin root 'T=$(mktemp -d); openssl pkey -in "pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:$LAB/secrets/root.user.pin" -out "$T/leak.pem"; echo "bytes written: $(wc -c < "$T/leak.pem")"; rm -rf "$T"'
  takeaway "An empty file: the token never handed over any key material."
  pause

  step "4. What does the SO PIN actually do? (runs in the sandbox)"
  predict "If you log in as the *user* but give the *SO* PIN, what happens?"
  if on_sandbox; then
    runin root 'pkcs11-tool --module "$P11" --token-label root-ca --login --pin "$(cat secrets/root.so.pin)" --list-objects 2>&1 | head -n 3'
    on_real
    takeaway "CKR_PIN_INCORRECT: the SO and user are separate roles. (We also saw that the SO can reset the user PIN and the keys survive, so protect the SO PIN equally.)"
  fi
  pause

  step "5. Use the key: sign inside the token, verify with the certificate"
  say "The signature is made by the private key in the token. We verify it with the public key taken from root.crt, which proves the certificate and the token hold the same key."
  runin root 'T=$(mktemp -d); echo "hello pki" > "$T/msg"
K="pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:$LAB/secrets/root.user.pin"
openssl dgst -sha384 -sign "$K" -out "$T/sig" "$T/msg"
openssl x509 -in certs/root.crt -noout -pubkey > "$T/pub.pem"
openssl dgst -sha384 -verify "$T/pub.pem" -signature "$T/sig" "$T/msg"
rm -rf "$T"'
  takeaway "Verified OK: the private key never left the token, yet its signature checks out against the public certificate."
  pause

  step "6. The same key, two encodings"
  say "We found that the provider hands OpenSSL the public key with the full curve definition, while pkcs11-tool names the curve. Compare them."
  predict "Which of the two will contain 'secp384r1', and which will spell out 'prime-field'?"
  runin root 'T=$(mktemp -d)
pkcs11-tool --module "$P11" --token-label root-ca --login --pin "$(cat secrets/root.user.pin)" --read-object --type pubkey --label root-key --output-file "$T/p.der" >/dev/null 2>&1
echo "--- from pkcs11-tool:"; openssl asn1parse -inform DER -in "$T/p.der" | head -n 5
echo "--- via the provider:"; openssl pkey -in "pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:$LAB/secrets/root.user.pin" -pubout -outform DER | openssl asn1parse -inform DER | head -n 6
rm -rf "$T"'
  takeaway "Same key, different encoding. Certificates must name the curve, which is why we built them from the pkcs11-tool public key with -force_pubkey."
  pause
}

# ================================================================ MODULE 4: Certificates and chain
m_certs() {
  title "Certificates and the chain"
  concept "A certificate binds a public key to a name and says what the key may do. The chain links each certificate to its issuer by key identifiers and signatures."

  step "1. Who issued whom?"
  run 'for c in root issuing server; do echo "== $c"; openssl x509 -in certs/$c.crt -noout -subject -issuer; done'
  takeaway "The Root is its own issuer (self-signed); each other certificate names the one above it."
  pause

  step "2. What is each certificate allowed to be?"
  predict "Which certificates are CAs, and what are their path length limits?"
  run 'for c in root issuing server; do echo "== $c"; openssl x509 -in certs/$c.crt -noout -ext basicConstraints,keyUsage; done'
  run 'openssl x509 -in certs/server.crt -noout -ext extendedKeyUsage,subjectAltName'
  takeaway "Root: CA, pathlen 1. Issuing: CA, pathlen 0 (no CAs below it). Server: CA:FALSE, serverAuth only, identity from the SAN."
  pause

  step "3. How are they linked? (AKI of the child = SKI of the parent)"
  run 'echo "issuing SKI:"; openssl x509 -in certs/issuing.crt -noout -ext subjectKeyIdentifier | tail -n 1
echo "server  AKI:"; openssl x509 -in certs/server.crt  -noout -ext authorityKeyIdentifier | tail -n 1
echo "root    SKI:"; openssl x509 -in certs/root.crt    -noout -ext subjectKeyIdentifier | tail -n 1
echo "issuing AKI:"; openssl x509 -in certs/issuing.crt -noout -ext authorityKeyIdentifier | tail -n 1'
  takeaway "The identifiers line up pairwise. This is how a validator picks the right parent from a pile of certificates, a pointer rather than a proof."
  pause

  step "4. Does the certificate belong to the key in the token?"
  run 'a=$(openssl x509 -in certs/issuing.crt -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum | cut -d" " -f1); echo "hash of the key inside issuing.crt: $a"'
  runin issuing '. ./scripts/lib.sh; echo "hash of the key inside the issuing token: $(tokpub issuing-ca issuing-key secrets/issuing.user.pin)"'
  takeaway "Same hash on both lines: the certificate's public key is the public half of the key held in the token."
  pause

  step "5. Validate the whole chain, including purpose and hostname"
  run 'openssl verify -show_chain -CAfile certs/root.crt -untrusted certs/issuing.crt -purpose sslserver -verify_hostname localhost certs/server.crt'
  takeaway "The Root is the trust anchor (we gave it with -CAfile); the Issuing CA is untrusted until it chains to it."
  pause

  step "6. pathlen:0 in action (temporary keys; nothing is saved)"
  say "We create a sub-CA below the Issuing CA, then a leaf below that. The Issuing CA will sign the sub-CA, but validators must reject the leaf."
  predict "Which verification passes: the sub-CA itself, the leaf below it, both, or neither?"
  runshowin issuing '(creates temporary keys, has the Issuing CA sign a test sub-CA, then a leaf below it; see Phase 3)' 'T=$(mktemp -d); rnd() { echo 0x$(head -c 16 /dev/urandom | od -An -tx1 | tr -d " \n"); }
openssl genpkey -propquery "provider=default" -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$T/subca.key"
openssl pkey -in "$T/subca.key" -pubout -out "$T/subca.pub"
printf "basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n" > "$T/ca.ext"
openssl x509 -new -force_pubkey "$T/subca.pub" -subj "/O=PKI Lab/CN=Test SubCA" -CA certs/issuing.crt -CAkey "pkcs11:token=issuing-ca;object=issuing-key;type=private?pin-source=file:$LAB/secrets/issuing.user.pin" -set_serial $(rnd) -days 30 -sha384 -extfile "$T/ca.ext" -out "$T/subca.crt"
openssl genpkey -propquery "provider=default" -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$T/leaf.key"
openssl pkey -in "$T/leaf.key" -pubout -out "$T/leaf.pub"
printf "basicConstraints=CA:FALSE\n" > "$T/leaf.ext"
openssl x509 -new -force_pubkey "$T/leaf.pub" -subj "/O=PKI Lab/CN=test-leaf.example" -CA "$T/subca.crt" -CAkey "$T/subca.key" -set_serial $(rnd) -days 30 -sha384 -extfile "$T/leaf.ext" -out "$T/leaf.crt"
cat certs/issuing.crt "$T/subca.crt" > "$T/untrusted.pem"
echo "== the sub-CA itself:"; openssl verify -CAfile certs/root.crt -untrusted certs/issuing.crt "$T/subca.crt"
echo "== a leaf BELOW the sub-CA:"; openssl verify -CAfile certs/root.crt -untrusted "$T/untrusted.pem" "$T/leaf.crt"
rm -rf "$T"'
  takeaway "The sub-CA validates, but the leaf below it fails with 'path length constraint exceeded'. The CA was willing to sign it; the constraint is enforced by the validator."
  pause
}

# ================================================================ MODULE 5: TLS
m_tls() {
  title "TLS: serve it, then break it"
  concept "A client checks two separate things: does the chain lead to a root I trust, and does the name I asked for appear in the certificate? Each failure has its own error."
  start_server || { pause; return; }
  say "Started a local TLS server (openssl s_server) on port $PORT: certificate = server.crt, chain sent = issuing.crt (the Root is not sent)."

  step "1. The happy path"
  run 'curl -sS -o /dev/null -w "HTTP %{http_code}, TLS verify result: %{ssl_verify_result} (0 = ok)\n" --cacert certs/root.crt https://localhost:@PORT@/'
  run 'openssl s_client -connect localhost:@PORT@ -servername localhost -CAfile certs/root.crt -verify_hostname localhost </dev/null 2>&1 | grep -E "^depth|^Verification|^Verified peername|^Verify return"'
  takeaway "Three levels were verified (Root, Issuing, leaf) and the name matched."
  pause

  step "2. Break it: the client does not trust your Root"
  predict "curl without --cacert uses the system trust store. What will it say?"
  run 'curl -sS -o /dev/null https://localhost:@PORT@/; echo "curl exit: $?"'
  takeaway "Error 20 'unable to get local issuer certificate' with curl exit 60: the server did its job; the CLIENT has no reason to trust your Root. Trust is granted on the client."
  pause

  step "3. Break it: the wrong hostname"
  predict "The chain is fully trusted this time. What is wrong?"
  run 'curl -sS -o /dev/null --cacert certs/root.crt --resolve wrong.example:@PORT@:127.0.0.1 https://wrong.example:@PORT@/; echo "curl exit: $?"'
  takeaway "The chain is fine but 'wrong.example' is not in the certificate's SAN. Names and trust are separate checks."
  pause

  step "4. Break it: the server forgets to send the intermediate"
  say "Restarting the server without its chain file..."
  start_server nochain || { pause; return; }
  predict "Error 20 appeared in step 2 too. Is the cause the same?"
  run 'curl -sS -o /dev/null --cacert certs/root.crt https://localhost:@PORT@/; echo "curl exit: $?"'
  run 'openssl s_client -connect localhost:@PORT@ -servername localhost -CAfile certs/root.crt </dev/null 2>&1 | grep -E "^depth|^Verification error|^Verify return"'
  takeaway "Same error 20, opposite cause: here the ROOT is trusted but the INTERMEDIATE is missing. The error text alone cannot tell you which; look at which certificates the server actually sent."
  stop_server
  say "Server stopped."
  pause
}

# ================================================================ MODULE T: Trace
m_trace() {
  title "Trace: watch one signature cross the layers"
  concept "When OpenSSL signs with a key in the token, the provider translates it into PKCS#11 calls to the SoftHSM module: start the module, find the token, log in, find the key, sign."
  predict "In what order do you expect: Login, FindObjects (find the key), Sign?"
  runin root 'T=$(mktemp -d); echo "trace me" > "$T/msg"
PKCS11_PROVIDER_DEBUG="file:$T/p11.log,level:2" openssl dgst -sha384 -sign "pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:$LAB/secrets/root.user.pin" -out "$T/sig" "$T/msg"
echo "signature bytes: $(wc -c < "$T/sig")"
echo "--- PKCS#11 calls in order (count of consecutive repeats) ---"
grep -o "Calling C_[A-Za-z]*" "$T/p11.log" | sed "s/Calling //" | uniq -c
rm -rf "$T"'
  say "How to read it: C_Initialize / C_GetSlotList = start the module and find the token. C_OpenSession / C_Login = open a session and check the PIN. C_FindObjects = find the key by label. C_SignInit / C_Sign = the signature itself, computed INSIDE the token."
  say "If the sign calls are missing from the list above, the debug level was too low to log them; the other calls still show the order."
  takeaway "OpenSSL asks, the provider translates, the module does the work, the token holds the key. Only the signature comes back."
  pause
}

# ================================================================ state-changing modules (sandbox only)
sandbox_fresh() { sandbox_down; on_sandbox; }
end_sandbox()   { on_real; sandbox_down; say "Sandbox deleted: your real lab was never touched."; }

# ================================================================ MODULE 6: Revocation
m_revoke() {
  title "Revocation and CRLs"
  concept "Revoking only edits the CA's ledger. Validators learn about it only when the CA signs a new CRL AND the client has that CRL. Until then, a revoked certificate still validates."
  say "Everything here runs in a throwaway sandbox copy of your lab."
  sandbox_fresh || { pause; return; }

  step "1. Issue a fresh certificate from the Issuing CA"
  runshowin issuing 'openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out demo/demo.localhost.key
openssl req -new -key demo/demo.localhost.key -config demo/demo.localhost.cnf -out demo/demo.localhost.csr' '. ./demo-lib.sh; mkcert demo.localhost'
  runin issuing 'openssl ca -config ca/issuing/openssl.cnf -in demo/demo.localhost.csr -out demo/demo.localhost.crt -batch -notext 2>&1 | grep -E "Signature ok|certified until|Database updated"
grep demo.localhost ca/issuing/db/index.txt | cut -f1,4'
  takeaway "The CA signed it and recorded it in the ledger: status V (valid), then the serial number."
  pause

  step "2. Publish fresh CRLs and validate the new certificate (the baseline)"
  runin root 'openssl ca -config ca/root/openssl.cnf -gencrl -out pub/root.crl 2>&1 | grep -v "^Using configuration"
openssl crl -in pub/root.crl -noout -lastupdate -nextupdate'
  runin issuing 'openssl ca -config ca/issuing/openssl.cnf -gencrl -out pub/issuing.crl 2>&1 | grep -v "^Using configuration"
openssl crl -in pub/issuing.crl -noout -lastupdate -nextupdate
cat pub/issuing.crl pub/root.crl > pub/crls.pem
. ./demo-lib.sh
chk demo/demo.localhost.crt'
  takeaway "OK. -crl_check_all needs a CRL for EVERY CA in the chain, which is why the Root signs an (empty) CRL too."
  pause

  step "3. Revoke it in the ledger, without publishing a new CRL"
  predict "Will validation fail right away?"
  runin issuing 'openssl ca -config ca/issuing/openssl.cnf -revoke demo/demo.localhost.crt -crl_reason keyCompromise 2>&1 | grep -E "Revoking|Database"
grep demo.localhost ca/issuing/db/index.txt | cut -f1,3
. ./demo-lib.sh
echo "-- validating with the CRL published BEFORE the revocation:"
chk demo/demo.localhost.crt'
  takeaway "Still OK! The ledger says R (revoked) but no validator has been told. The gap between revoking and publishing is the main weakness of CRLs."
  pause

  step "4. Publish a new CRL"
  runin issuing 'openssl ca -config ca/issuing/openssl.cnf -gencrl -out pub/issuing.crl 2>&1 | grep -v "^Using configuration"
cat pub/issuing.crl pub/root.crl > pub/crls.pem
echo "-- revoked serials on the new CRL (includes any revocations already in your ledger):"
openssl crl -in pub/issuing.crl -noout -text | grep -E "Serial Number|Key Compromise"
. ./demo-lib.sh
echo "-- the revoked certificate:"; chk demo/demo.localhost.crt
echo "-- the control (server.crt, never revoked):"; chk certs/server.crt'
  takeaway "Error 23 'certificate revoked' at depth 0 for the revoked certificate, while the control still validates. The CRL is signed by the key inside the Issuing token."
  pause

  step "5. Break the machinery: three ways validation fails around CRLs"
  predict "Using only the Issuing CRL: will -crl_check (leaf only) pass? Will -crl_check_all? What if there is no CRL at all?"
  runin issuing 'V="openssl verify -CAfile certs/root.crt -untrusted certs/issuing.crt"
echo "-- leaf-only check (-crl_check), Issuing CRL only:"; $V -CRLfile pub/issuing.crl -crl_check certs/server.crt
echo "-- whole-chain check (-crl_check_all), Issuing CRL only:"; $V -CRLfile pub/issuing.crl -crl_check_all certs/server.crt
echo "-- no CRL at all, but revocation checking required:"; $V -crl_check certs/server.crt'
  takeaway "Error 3 'unable to get certificate CRL': at depth 1 it means the ROOT's CRL is missing (the Issuing CA's own certificate cannot be checked); at depth 0 it means the Issuing CRL is missing. A validator that cannot find a CRL fails closed."
  predict "Now a CRL that has expired. Which certificate will fail: the revoked one, the good one, or both?"
  runin issuing 'openssl ca -config ca/issuing/openssl.cnf -gencrl -crlsec 1 -out stale.crl 2>&1 | grep -v "^Using configuration"
openssl crl -in stale.crl -noout -nextupdate
sleep 3
cat stale.crl pub/root.crl > stale.pem
openssl verify -CAfile certs/root.crt -untrusted certs/issuing.crt -CRLfile stale.pem -crl_check_all certs/server.crt'
  takeaway "Error 12 'CRL has expired': the GOOD certificate fails because its CRL went stale. If a CA stops publishing, every certificate it issued stops validating."
  echo
  say "Cheat sheet:  error 23 = on the CRL (revoked).  error 3 = no CRL found.  error 12 = CRL expired."
  end_sandbox
  pause
}

# ================================================================ MODULE 7: Policy lab
m_policy() {
  title "Policy lab: what a CA must not copy from a request"
  concept "A CSR is the requester's wish list. The CA's profile decides what really goes into the certificate. If the CA copies everything the request asks for, a requester can award itself powers."
  say "Everything here runs in a throwaway sandbox copy of your lab."
  sandbox_fresh || { pause; return; }

  step "1. A request that asks to be a CA"
  runshowin issuing 'openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out demo/evil.localhost.key
openssl req -new -key demo/evil.localhost.key -config demo/evil.localhost.cnf -out demo/evil.localhost.csr' '. ./demo-lib.sh; mkevil evil.localhost'
  run 'openssl req -in demo/evil.localhost.csr -noout -text | grep -A6 "Requested Extensions"'
  takeaway "The requester put CA:TRUE and keyCertSign in its own request. A request is just a claim."
  pause

  step "2. The CA signs it with its real policy (copy_extensions = copy)"
  predict "Will the certificate be a CA? Will the SAN be in it?"
  runin issuing 'grep copy_extensions ca/issuing/openssl.cnf
openssl ca -config ca/issuing/openssl.cnf -in demo/evil.localhost.csr -out demo/evil-copy.crt -batch -notext 2>&1 | grep -E "Signature ok|Database updated"
openssl x509 -in demo/evil-copy.crt -noout -ext basicConstraints,keyUsage,subjectAltName'
  takeaway "CA:FALSE and Digital Signature: the CA's profile won. 'copy' only fills in extensions the profile does not set, such as the SAN. (Note the SAN was still copied verbatim: a real CA must also check that the requester controls those names.)"
  pause

  step "3. The same request, with copy_extensions = copyall"
  predict "What changes in the certificate this time?"
  runin issuing 'sed "s/^copy_extensions  = copy/copy_extensions  = copyall/" ca/issuing/openssl.cnf > demo/copyall.cnf
grep copy_extensions demo/copyall.cnf
openssl ca -config demo/copyall.cnf -in demo/evil.localhost.csr -out demo/evil-all.crt -batch -notext 2>&1 | grep -E "Signature ok|Database updated"
openssl x509 -in demo/evil-all.crt -noout -ext basicConstraints,keyUsage'
  takeaway "CA:TRUE and Certificate Sign: the Issuing CA just signed a certificate that is itself a CA. That one setting is the whole vulnerability."
  pause

  step "4. How much damage can the rogue CA do?"
  say "We use the rogue CA's key to mint a certificate for bank.example, then validate it."
  predict "Is the rogue CA certificate itself valid? Is the bank.example certificate?"
  run '. ./demo-lib.sh
newkey demo/victim.key; openssl pkey -in demo/victim.key -pubout -out demo/victim.pub
printf "basicConstraints=CA:FALSE\n" > demo/v.ext
openssl x509 -new -force_pubkey demo/victim.pub -subj "/O=PKI Lab/CN=bank.example" -CA demo/evil-all.crt -CAkey demo/evil.localhost.key -set_serial $(rnd) -days 30 -sha384 -extfile demo/v.ext -out demo/victim.crt
cat certs/issuing.crt demo/evil-all.crt > demo/chain.pem
echo "-- the rogue CA certificate itself:"; openssl verify -CAfile certs/root.crt -untrusted certs/issuing.crt demo/evil-all.crt
echo "-- a certificate it minted for bank.example:"; openssl verify -CAfile certs/root.crt -untrusted demo/chain.pem demo/victim.crt'
  takeaway "The rogue CA certificate is VALID (the policy mistake was real), but anything it signs fails with 'path length constraint exceeded' because the Issuing CA carries pathlen:0. Defence in depth: fix the policy AND keep the constraints."
  end_sandbox
  pause
}

# ================================================================ MODULE 8: Backup, disaster, restore
DEMO_PASS="demo-passphrase-not-secret"
m_backup() {
  title "Backup, disaster, restore"
  concept "A CA is more than its keys: the ledgers decide what it remembers revoking. A SoftHSM token is a folder of files, so a backup is a file copy. An untested backup is only a hope, so we destroy the originals and prove the restore works."
  say "Runs in a sandbox. The backup passphrase here is the throwaway '$DEMO_PASS' (your real backups use your own). The real scripts baseline.sh, disaster.sh and verify-restore.sh from your lab do the heavy lifting."
  sandbox_fresh || { pause; return; }
  local old_max=$RUN_MAX; RUN_MAX=70

  step "1. Record a baseline: facts a correct restore must reproduce"
  run 'scripts/baseline.sh'
  takeaway "Token serials and public-key hashes. After the restore we will check that they come back identical."
  pause

  step "2. Back up: archive, encrypt, checksum"
  run 'mkdir -p backup && tar --create --file backup/pki-backup-demo.tar tokens ca certs pub docs conf scripts env.sh
gpg --batch --yes --pinentry-mode loopback --passphrase "'"$DEMO_PASS"'" --symmetric --cipher-algo AES256 --output backup/pki-backup-demo.tar.gpg backup/pki-backup-demo.tar
rm backup/pki-backup-demo.tar
( cd backup && sha256sum pki-backup-demo.tar.gpg | tee pki-backup-demo.tar.gpg.sha256 )
echo "files in the archive: $(gpg --batch --pinentry-mode loopback --passphrase "'"$DEMO_PASS"'" --decrypt backup/pki-backup-demo.tar.gpg 2>/dev/null | tar --list | wc -l)"
echo "PIN files in the archive: $(gpg --batch --pinentry-mode loopback --passphrase "'"$DEMO_PASS"'" --decrypt backup/pki-backup-demo.tar.gpg 2>/dev/null | tar --list | grep -c secrets)"'
  takeaway "The tokens, ledgers, certificates and CRLs are in, encrypted. The PINs are deliberately NOT in the archive: keep them in a password manager, separate from the backup."
  pause

  step "3. The disaster: the tokens and ledgers are gone"
  run 'scripts/disaster.sh --yes'
  takeaway "No slot for root-ca: without the token files the CA's keys no longer exist. (The script MOVES things aside, it never deletes.)"
  pause

  step "4. Restore into a fresh directory"
  say "We copy the user PINs from the sandbox's secrets/ to stand in for 'typed from your password manager'."
  run '( cd backup && sha256sum -c pki-backup-demo.tar.gpg.sha256 )
mkdir restored && chmod 700 restored
gpg --batch --pinentry-mode loopback --passphrase "'"$DEMO_PASS"'" --decrypt backup/pki-backup-demo.tar.gpg 2>/dev/null | tar --extract --directory restored --file -
for t in root issuing; do printf "directories.tokendir = %s/restored/tokens/%s\nobjectstore.backend = file\nlog.level = INFO\n" "$PWD" "$t" > restored/conf/$t.softhsm2.conf; done
chmod 700 restored/tokens restored/tokens/*
mkdir -p restored/secrets && chmod 700 restored/secrets && cp secrets/root.user.pin secrets/issuing.user.pin restored/secrets/
ls restored'
  takeaway "Checksum OK, decrypted, extracted, and the token paths rewritten for the new location: the backup does not depend on the old directory."
  pause

  step "5. Prove it: is the restored CA the same CA?"
  predict "What should differ from the original, and what must be identical?"
  run 'scripts/verify-restore.sh restored'
  takeaway "Same serials, same keys (matching the ORIGINAL certificates), signatures verify, new CRLs validate, and the restored CA can issue. That is the proof."
  pause

  step "6. Break the restore on purpose"
  run 'mkdir -p bad && cp backup/pki-backup-demo.tar.gpg backup/pki-backup-demo.tar.gpg.sha256 bad/
printf "\xff" | dd of=bad/pki-backup-demo.tar.gpg bs=1 seek=200 conv=notrunc status=none
echo "-- a corrupted archive:"; ( cd bad && sha256sum -c pki-backup-demo.tar.gpg.sha256 )
echo "-- the wrong passphrase:"; gpg --batch --pinentry-mode loopback --passphrase wrong --decrypt backup/pki-backup-demo.tar.gpg 2>&1 >/dev/null | tail -n 2'
  takeaway "The checksum catches corruption, and without the passphrase the backup is unreadable. Store the passphrase and PINs separately from the archive, and test them."
  RUN_MAX=$old_max
  end_sandbox
  pause
}

# ================================================================ MODULE 9: Credentials
m_creds() {
  title "Credentials: PINs, the SO role, and stray characters"
  concept "A restore is only as good as the credentials you can produce. Two things went wrong in our own drill: a pasted PIN carried an extra character, and the SO PIN turned out to be as powerful as the user PIN."
  say "Everything here runs in a throwaway sandbox copy of your lab."
  sandbox_fresh || { pause; return; }

  step "1. A pasted PIN with one stray character"
  predict "Will pkcs11-tool and the OpenSSL provider treat the extra character the same way?"
  runin root 'printf "%s " "$(cat secrets/root.user.pin)" > pasted.pin
echo "original: $(wc -c < secrets/root.user.pin) bytes, pasted: $(wc -c < pasted.pin) bytes"
cmp -s secrets/root.user.pin pasted.pin && echo "same content" || echo "DIFFERENT content"
echo "-- pkcs11-tool with the pasted PIN:"
pkcs11-tool --module "$P11" --token-label root-ca --login --pin "$(cat pasted.pin)" --list-objects 2>&1 | head -n 2
echo "-- OpenSSL provider with the pasted PIN file:"
openssl pkey -in "pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:$LAB/pasted.pin" -pubout -out pasted.pem >/dev/null 2>&1
[ -s pasted.pem ] && echo "provider: accepted it" || echo "provider: rejected it"'
  takeaway "Compare the two lines above: different tools can treat the same stray character differently, which is how our restore drill half-worked. The only reliable check is the byte count (32) before you trust a PIN."
  pause

  step "2. The SO PIN can set a new user PIN"
  predict "After an SO reset: does the OLD user PIN work? Do the keys survive?"
  runin root 'NEW=$(openssl rand -hex 16)
pkcs11-tool --module "$P11" --token-label root-ca --login --login-type so --so-pin "$(cat secrets/root.so.pin)" --init-pin --pin "$NEW"
echo "-- the OLD user PIN:"
pkcs11-tool --module "$P11" --token-label root-ca --login --pin "$(cat secrets/root.user.pin)" --list-objects 2>&1 | head -n 2
echo "-- the NEW user PIN, and the key:"
pkcs11-tool --module "$P11" --token-label root-ca --login --pin "$NEW" --list-objects | grep -E "label|Access" | head -n 4'
  takeaway "The old PIN is dead, the new one works, and root-key is still there. The SO role can recover a lost user PIN WITHOUT losing the keys, so it is as powerful as the user: protect the SO PIN equally."
  pause

  step "3. Does the reset key still sign?"
  say "We save the reset user PIN into the sandbox, sign something and verify it against the ORIGINAL root certificate."
  runin root 'NEW=$(openssl rand -hex 16)
pkcs11-tool --module "$P11" --token-label root-ca --login --login-type so --so-pin "$(cat secrets/root.so.pin)" --init-pin --pin "$NEW" >/dev/null 2>&1
printf "%s" "$NEW" > secrets/root.user.pin
echo "after reset" > msg
openssl dgst -sha384 -sign "pkcs11:token=root-ca;object=root-key;type=private?pin-source=file:$LAB/secrets/root.user.pin" -out sig msg
openssl x509 -in certs/root.crt -noout -pubkey > pub.pem
openssl dgst -sha384 -verify pub.pem -signature sig msg'
  takeaway "Verified OK: the same key, now behind a new PIN, still matches the original certificate."
  echo
  say "What if BOTH the user PIN and the SO PIN are lost? There is no way in: re-initialising a token destroys its keys. That is why all four PINs belong in a password manager and are tested in every restore drill. (We deliberately do not demonstrate guessing PINs: repeated failures can lock a token.)"
  end_sandbox
  pause
}

# ================================================================ settings and stubs
onoff() { [ "$1" = 1 ] && echo on || echo off; }

m_settings() {
  local c
  while :; do
    title "Settings"
    echo "  1) predict mode:   $(onoff $PREDICT)   (asks for your guess before each reveal)"
    echo "  2) pause mode:     $(onoff $PAUSE)   (waits for Enter between steps)"
    echo "  3) transcript:     $(onoff $TRANSCRIPT)   ${TFILE:+($TFILE)}"
    echo "  4) sandbox:        ${SBX:-not created}"
    echo "  5) create the sandbox now and test it"
    echo "  6) delete the sandbox"
    echo "  b) back"
    read -r -p "settings> " c || return
    case $c in
      1) PREDICT=$((1-PREDICT)) ;;
      2) PAUSE=$((1-PAUSE)) ;;
      3) TRANSCRIPT=$((1-TRANSCRIPT))
         if [ "$TRANSCRIPT" = 1 ] && [ -z "$TFILE" ]; then
           mkdir -p "$LABDIR/demo-transcripts"; TFILE="$LABDIR/demo-transcripts/demo-$(date +%Y%m%d-%H%M%S).md"
           printf '# PKI lab demo transcript, %s\n' "$(date)" >"$TFILE"
         fi ;;
      5) if sandbox_up; then RUNBASE=$SBX; runin root 'softhsm2-util --show-slots | grep -E "Serial number|Label"'; RUNBASE=""; fi; pause ;;
      6) sandbox_down; say "Sandbox deleted." ;;
      b|B|q|"") return ;;
    esac
  done
}

preflight() {
  local f missing=0
  for f in env.sh scripts/lib.sh certs/root.crt certs/issuing.crt ca/root/openssl.cnf ca/issuing/openssl.cnf; do
    [ -e "$LABDIR/$f" ] || { printf '  %s[FAIL]%s missing %s\n' "$C_R" "$C_OFF" "$LABDIR/$f"; missing=1; }
  done
  [ "$missing" = 0 ] || { echo "This does not look like the pki-lab directory. Put the script in pki-lab/scripts/."; exit 1; }
}

menu() {
  printf '\n%s+--------------------------------------------------+%s\n' "$C_C" "$C_OFF"
  printf '%s|%s  PKI Lab Demo   predict:%-3s pause:%-3s sandbox:%-3s%s|%s\n' "$C_C" "$C_B" "$(onoff $PREDICT)" "$(onoff $PAUSE)" "$([ -n "$SBX" ] && echo up || echo off)" "$C_C" "$C_OFF"
  printf '%s+--------------------------------------------------+%s\n' "$C_C" "$C_OFF"
  cat <<'EOF'
  1) Doctor      is the toolchain wired up?
  2) Dashboard   expiry dates and lab health
  3) The HSM     tokens, keys, extraction, SO vs user
  4) Certificates and the chain
  5) TLS         serve it, then break it
  6) Revocation and CRLs     (sandbox)
  7) Policy lab: copy vs copyall   (sandbox)
  8) Backup, disaster, restore     (sandbox)
  9) Credentials: PINs, SO power   (sandbox)
  t) Trace       one signature across the layers
  s) Settings    q) Quit
EOF
}

dispatch() {
  case $1 in
    1) m_doctor ;;
    2) m_dashboard ;;
    3) m_hsm ;;
    4) m_certs ;;
    5) m_tls ;;
    6) m_revoke ;;
    7) m_policy ;;
    8) m_backup ;;
    9) m_creds ;;
    t|T) m_trace ;;
    s|S) m_settings ;;
    q|Q) exit 0 ;;
    *) echo "  unknown choice: $1" ;;
  esac
}

preflight
if [ "$TRANSCRIPT" = 1 ]; then
  mkdir -p "$LABDIR/demo-transcripts"; TFILE="$LABDIR/demo-transcripts/demo-$(date +%Y%m%d-%H%M%S).md"
  printf '# PKI lab demo transcript, %s\n' "$(date)" >"$TFILE"
fi
if [ -n "$ONE_MODULE" ]; then dispatch "$ONE_MODULE"; exit 0; fi
while :; do
  menu
  read -r -p "choice> " ch || exit 0
  dispatch "$ch"
done
