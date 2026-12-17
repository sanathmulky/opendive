#!/bin/bash
# Create a persistent local self-signed code-signing identity ("OpenDive Local Signing")
# in a dedicated keychain so macOS TCC permissions (Accessibility, Screen Recording,
# Microphone) and Keychain ACLs survive rebuilds.
set -euo pipefail

NAME="OpenDive Local Signing"
KC="$HOME/Library/Keychains/opendive-signing.keychain-db"
PASS_DIR="$HOME/Library/Application Support/OpenDive"
PASS_FILE="$PASS_DIR/signing-keychain.pass"

if [ -f "$KC" ] && [ -f "$PASS_FILE" ]; then
  security unlock-keychain -p "$(cat "$PASS_FILE")" "$KC" 2>/dev/null || true
  if security find-identity -p codesigning "$KC" 2>/dev/null | grep -q "$NAME"; then
    echo "Local signing identity '$NAME' already exists in $KC"
    exit 0
  fi
fi

mkdir -p "$PASS_DIR"
PASS="$(openssl rand -hex 24)"
umask 077
printf '%s' "$PASS" > "$PASS_FILE"
chmod 600 "$PASS_FILE"

TMPDIR_CERT="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_CERT"' EXIT

cat > "$TMPDIR_CERT/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no

[ dn ]
CN = $NAME

[ ext ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMPDIR_CERT/key.pem" -out "$TMPDIR_CERT/cert.pem" \
  -config "$TMPDIR_CERT/cert.cnf" 2>/dev/null

openssl pkcs12 -export -legacy -out "$TMPDIR_CERT/id.p12" \
  -inkey "$TMPDIR_CERT/key.pem" -in "$TMPDIR_CERT/cert.pem" \
  -passout "pass:$PASS" 2>/dev/null || \
openssl pkcs12 -export -out "$TMPDIR_CERT/id.p12" \
  -inkey "$TMPDIR_CERT/key.pem" -in "$TMPDIR_CERT/cert.pem" \
  -passout "pass:$PASS" 2>/dev/null

rm -f "$KC"
security create-keychain -p "$PASS" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$PASS" "$KC"
security import "$TMPDIR_CERT/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASS" "$KC" >/dev/null

echo "Created local signing identity '$NAME' in $KC"
