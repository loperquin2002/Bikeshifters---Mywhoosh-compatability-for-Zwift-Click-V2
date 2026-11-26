#!/usr/bin/env bash
# Creates a self-signed code-signing certificate ("BikeShifters Local Signing") in your login
# keychain. Signing every build with the same certificate gives the app a stable identity, which is
# what macOS ties its permissions to.
#
# It isn't marked as trusted anywhere – fine for personal use, not for distributing the app.
set -euo pipefail

NAME="${CERT_NAME:-BikeShifters Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "Certificate \"$NAME\" already exists."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
OPENSSL=/usr/bin/openssl   # LibreSSL: its PKCS#12 output imports cleanly into the keychain

cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
PASS="$("$OPENSSL" rand -hex 16)"
"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/cert.p12" -passout "pass:$PASS"

# -T lets codesign use the private key without a keychain prompt.
security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "Created certificate \"$NAME\" in your login keychain."
