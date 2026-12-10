# shared helpers (sourced, not run)
# openssl commands that load the pkcs11 provider exit 139 at shutdown (SoftHSM crash);
# the work is finished by then, so treat 139 as success and always check the output.
ossl() { "$@" || [ $? -eq 139 ]; }

# "label serial" for each initialised token visible through $SOFTHSM2_CONF
tokens() { softhsm2-util --show-slots | awk '/Serial number:/{s=$3} /Label:/{ if ($2!="") print $2, s }'; }

# sha256 of a token's public key (DER): tokpub TOKEN_LABEL KEY_LABEL PIN_FILE
tokpub() {
  local tmp; tmp=$(mktemp)
  pkcs11-tool --module "$P11" --token-label "$1" --login --pin "$(cat "$3")" \
    --read-object --type pubkey --label "$2" --output-file "$tmp" >/dev/null
  openssl pkey -pubin -inform DER -in "$tmp" -outform DER | sha256sum | cut -d' ' -f1
  rm -f "$tmp"
}

# sha256 of the public key inside a certificate
certpub() { openssl x509 -in "$1" -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum | cut -d' ' -f1; }
