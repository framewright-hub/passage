#!/bin/zsh
# One time setup of a local code signing identity for development builds.
#
# macOS ties permissions such as Accessibility to an app's signature. An ad hoc signature changes with
# every build, so the permission is lost each time. A self signed certificate gives every build the same
# identity. The certificate lives in its own keychain, separate from the login keychain, with a random
# password kept in ~/.config/passage. Nothing here is trusted by macOS for anything else.
#
# To undo: security delete-keychain ~/Library/Keychains/passage-signing.keychain-db
set -e
NAME="Passage Local Signing"
KEYCHAIN="$HOME/Library/Keychains/passage-signing.keychain-db"
CONFIG="$HOME/.config/passage"
PWFILE="$CONFIG/signing-keychain-password"

if [ -f "$KEYCHAIN" ] && [ -f "$PWFILE" ]; then
  echo "Signing keychain already exists: $KEYCHAIN"
  exit 0
fi

mkdir -p "$CONFIG"
chmod 700 "$CONFIG"
umask 077
openssl rand -hex 24 > "$PWFILE"
PW="$(cat "$PWFILE")"

WORK="$(mktemp -d)"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$NAME" \
  -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" -out "$WORK/identity.p12" -passout "pass:$PW" 2>/dev/null

security create-keychain -p "$PW" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"
security unlock-keychain -p "$PW" "$KEYCHAIN"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PW" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$KEYCHAIN" > /dev/null

# The private key now lives only in the keychain.
/bin/rm -f "$WORK/key.pem" "$WORK/cert.pem" "$WORK/identity.p12"
/bin/rmdir "$WORK"
echo "Created signing identity \"$NAME\" in $KEYCHAIN"
