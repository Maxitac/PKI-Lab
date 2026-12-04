# usage (from pki-lab):  source env.sh [scratch|root|issuing]
export LAB="$PWD"
export P11=/usr/lib/x86_64-linux-gnu/softhsm/libsofthsm2.so
export OPENSSL_CONF="$LAB/conf/openssl-p11.cnf"
export HSM="${1:-scratch}"
export SOFTHSM2_CONF="$LAB/conf/$HSM.softhsm2.conf"
echo "env: LAB=$LAB  token set=$HSM"
