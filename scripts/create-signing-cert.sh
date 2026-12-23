#!/bin/bash
# One-time setup: creates a free, self-signed code signing certificate in your login keychain.
# Builds signed with it look like the same app to macOS every time, so permissions
# (audio recording, microphone) are remembered across updates. No Apple Developer account needed.
# macOS will ask for your password once to trust the certificate for code signing.
set -euo pipefail
NAME="AuxBay Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$KEYCHAIN" | grep -q "$NAME"; then
  echo "\"$NAME\" already exists."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cfg" <<CFG
[req]
distinguished_name = dn
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CFG

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cfg" -extensions ext
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/identity.p12" -passout pass:auxbay -name "$NAME"

security import "$TMP/identity.p12" -k "$KEYCHAIN" -P auxbay -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
echo "Created \"$NAME\". Future builds will be signed with it."
