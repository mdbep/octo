#!/bin/bash
# Compila Octo y genera dist/Octo.app y dist/Octo.dmg.
#   scripts/build-app.sh            compila y empaqueta
#   scripts/build-app.sh --install  además lo copia a /Applications y lo abre
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh   firma con esa identidad
set -euo pipefail

cd "$(dirname "$0")/.."
APP="dist/Octo.app"

swift build -c release

rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Octo" "$APP/Contents/MacOS/Octo"
strip -rSTx "$APP/Contents/MacOS/Octo"
cp Resources/Info.plist "$APP/Contents/Info.plist"

ICONSET="$(mktemp -d)/AppIcon.iconset"
swift scripts/make-icon.swift Resources/AppIcon.svg "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)"
fi
if [ -n "$IDENTITY" ] && codesign --force --options runtime --sign "$IDENTITY" "$APP" 2>/dev/null; then
    echo "Firmado con una identidad de desarrollo."
else
    codesign --force --sign - "$APP"
    echo "Firmado ad hoc."
fi

STAGING="$(mktemp -d)"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Octo" -srcfolder "$STAGING" -ov -format UDZO -quiet dist/Octo.dmg
echo "Listo: $APP y dist/Octo.dmg"

if [ "${1:-}" = "--install" ]; then
    pkill -x Octo 2>/dev/null && sleep 1 || true
    rm -rf /Applications/Octo.app
    cp -R "$APP" /Applications/
    open /Applications/Octo.app
    echo "Instalado en /Applications y abierto."
fi
