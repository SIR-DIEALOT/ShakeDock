#!/bin/bash
# One-time: makes the signing certificate the release workflow uses, so every release is signed by the
# SAME identity. That is what lets macOS keep people's Accessibility permission across updates.
#
# Run it ONCE and keep the .p12 file safe. Never make a second certificate: a new one would make
# macOS ask everybody for permissions again.
set -euo pipefail
OUTDIR="${1:-$HOME/ShakeDock-signing}"
PASSWORD="$(openssl rand -hex 12)"
mkdir -p "$OUTDIR"
cat > "$OUTDIR/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = ShakeDock Local Signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$OUTDIR/cert.cnf" \
    -keyout "$OUTDIR/key.pem" -out "$OUTDIR/cert.pem" >/dev/null 2>&1
/usr/bin/openssl pkcs12 -export -inkey "$OUTDIR/key.pem" -in "$OUTDIR/cert.pem" \
    -out "$OUTDIR/ShakeDock-signing.p12" -name "ShakeDock Local Signing" -passout "pass:$PASSWORD" >/dev/null 2>&1
rm -f "$OUTDIR/key.pem" "$OUTDIR/cert.cnf"
base64 -i "$OUTDIR/ShakeDock-signing.p12" | tr -d '\n' > "$OUTDIR/SIGNING_P12_BASE64.txt"
echo "$PASSWORD" > "$OUTDIR/SIGNING_P12_PASSWORD.txt"

cat <<MSG

Done. Files are in: $OUTDIR

Add two secrets in your GitHub repository (Settings > Secrets and variables > Actions > New repository secret):
  SIGNING_P12_BASE64    = the contents of  $OUTDIR/SIGNING_P12_BASE64.txt
  SIGNING_P12_PASSWORD  = the contents of  $OUTDIR/SIGNING_P12_PASSWORD.txt

Then BACK UP the folder (a password manager or private drive) and don't commit it to the repository.
MSG
