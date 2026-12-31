#!/bin/sh
# Builds dist/Edgeglide.app, or the .app given as $1.
#
# The hardened runtime stops other programs from loading code into the app to borrow its
# Accessibility permission. The signature decides who else could pose as it:
# - SIGN_ID, or a certificate named "Edgeglide Signing" in your keychain, keeps the permission
#   between builds, and only that certificate can make a build macOS takes for this app.
# - Without one, the signature fits this exact build only, and macOS asks again after a rebuild.
set -eu
out=${1:-}
case "$out" in ""|/*.app) ;; *.app) out="$PWD/$out" ;; *) echo "usage: bundle.sh [path/to/Name.app]" >&2; exit 2 ;; esac
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
app=${out:-$PWD/dist/Edgeglide.app}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
new="$work/Edgeglide.app"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources" "$(dirname "$app")"
blood build edgeglide.main -o "$new/Contents/MacOS/edgeglide"
strip -x "$new/Contents/MacOS/edgeglide"
cp Info.plist "$new/Contents/Info.plist"
cp icon/built/Assets.car icon/built/AppIcon.icns "$new/Contents/Resources/"
cp LICENSE "$new/Contents/Resources/LICENSE.txt"
cp "$HOME/.blood/default/THIRD-PARTY-NOTICES.md" "$HOME/.blood/default/UNICODE-LICENSE.txt" "$new/Contents/Resources/"
id=${SIGN_ID:-$(security find-identity -p codesigning | awk '/"Edgeglide Signing"/ {print $2; exit}')}
codesign --force --options runtime --sign "${id:--}" "$new"
codesign --verify --strict "$new"
rm -rf "$app"
mv "$new" "$app"
echo "built $app"
