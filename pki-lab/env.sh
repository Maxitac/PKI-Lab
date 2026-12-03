# source me from the pki-lab directory:  source env.sh
export LAB="$PWD"
export P11=/usr/lib/x86_64-linux-gnu/softhsm/libsofthsm2.so
export SOFTHSM2_CONF="$LAB/conf/scratch.softhsm2.conf"
export OPENSSL_CONF="$LAB/conf/openssl-p11.cnf"
echo "pki-lab env active: $LAB"
