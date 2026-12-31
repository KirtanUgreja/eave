#!/bin/sh
# Builds dist/Edgeglide.app. The signature names the app by its identifier alone, so macOS keeps
# the Accessibility permission between builds. That is fine for your own Mac; to give the app to
# others, set SIGN_ID to a Developer ID certificate.
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
app=dist/Edgeglide.app
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
blood build edgeglide.main -o "$work/edgeglide"
cp "$work/edgeglide" "$app/Contents/MacOS/edgeglide"
cp Info.plist "$app/Contents/Info.plist"
cp icon/built/Assets.car icon/built/AppIcon.icns "$app/Contents/Resources/"
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --sign "$SIGN_ID" "$app"
else
  codesign --force --sign - -r='designated => identifier "local.edgeglide"' "$app"
fi
echo "built $app"
