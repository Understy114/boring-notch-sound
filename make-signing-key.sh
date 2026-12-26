#!/bin/bash
# Creates a free signing key on this Mac, so macOS sees every build as the same app and keeps its permissions.
# Run it once. The key stays in its own keychain file, and build.sh uses it from then on.
set -euo pipefail
label="Boring Notch Sound signing"
keychain="$HOME/Library/Keychains/boring-notch-signing.keychain-db"
[ ! -e "$keychain" ] || { echo "There is already a key in $keychain"; exit 0; }
umask 077
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/config" <<C
[req]
distinguished_name=name
x509_extensions=use
prompt=no
[name]
CN=$label
[use]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
/usr/bin/openssl rand -hex 24 | tr -d '\n' > "$work/pass"
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 7300 -config "$work/config" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$label" -out "$work/key.p12" -passout "file:$work/pass"
pass=$(cat "$work/pass")
security create-keychain -p "$pass" "$keychain"
security set-keychain-settings "$keychain"
security import "$work/key.p12" -k "$keychain" -P "$pass" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$keychain" >/dev/null
# The login keychain keeps the password, so builds can unlock the key without asking.
security add-generic-password -U -a "$USER" -s "$label" -w "$pass" -T /usr/bin/security
echo "Created a signing key in $keychain"
