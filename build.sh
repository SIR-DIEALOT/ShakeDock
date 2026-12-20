#!/bin/bash
# Builds build/ShakeDock.app (needs Xcode or Command Line Tools)
set -euo pipefail
cd "$(dirname "$0")"

IDENTITY="ShakeDock Local Signing"

# --- A stable signing certificate, so macOS keeps your permissions across updates -----------------
have_identity() {
    security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""
}

create_identity() {
    local tmp keychain
    tmp="$(mktemp -d)"
    keychain="$(security default-keychain -d user 2>/dev/null | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')"
    [ -n "$keychain" ] || keychain="$HOME/Library/Keychains/login.keychain-db"
    cat > "$tmp/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.cnf" \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/id.p12" \
        -name "$IDENTITY" -passout pass:shakedock >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
    security import "$tmp/id.p12" -k "$keychain" -P shakedock -T /usr/bin/codesign >/dev/null 2>&1 \
        || { rm -rf "$tmp"; return 1; }
    echo "One-time step: macOS may ask you to trust the ShakeDock signing certificate."
    echo "Enter your Mac password if it asks, and click Always Allow if it asks about codesign."
    security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$tmp/cert.pem" >/dev/null 2>&1 || true
    rm -rf "$tmp"
    return 0
}

# Universal binary (Apple silicon + Intel). Falls back to the host architecture if that fails.
ARCHS="--arch arm64 --arch x86_64"
if ! swift build -c release $ARCHS; then
    echo "Universal build failed, building for this Mac only."
    ARCHS=""
    swift build -c release
fi
BIN="$(swift build -c release $ARCHS --show-bin-path)"
APP="build/ShakeDock.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ShakeDock" "$APP/Contents/MacOS/ShakeDock"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

SIGNED_WITH="adhoc"
if have_identity || create_identity; then
    if have_identity && codesign --force --deep --sign "$IDENTITY" "$APP" >/dev/null 2>&1; then
        SIGNED_WITH="identity"
    fi
fi
if [ "$SIGNED_WITH" = "adhoc" ]; then
    echo "Note: a stable signing certificate couldn't be used, so this build is signed ad hoc."
    echo "macOS will ask for permissions again after each update."
    codesign --force --deep --sign - "$APP"
fi
echo "$SIGNED_WITH" > build/SIGNING
echo "Built $APP (signed: $SIGNED_WITH)"
