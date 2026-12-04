# usage (from pki-lab):  source env.sh [scratch|root|issuing]
export LAB="$PWD"
export P11=/usr/lib/x86_64-linux-gnu/softhsm/libsofthsm2.so
export HSM="${1:-scratch}"
export SOFTHSM2_CONF="$LAB/conf/$HSM.softhsm2.conf"
if [ -f "$LAB/ca/$HSM/openssl.cnf" ]; then
  export OPENSSL_CONF="$LAB/ca/$HSM/openssl.cnf"
else
  export OPENSSL_CONF="$LAB/conf/openssl-p11.cnf"
fi
echo "env: HSM=$HSM  OPENSSL_CONF=$OPENSSL_CONF"
