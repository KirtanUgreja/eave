#!/bin/sh
# Builds dist/Eave.app, or the .app given as $1, for Apple silicon and Intel both.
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
app=${out:-$PWD/dist/Eave.app}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
new="$work/Eave.app"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources" "$(dirname "$app")"
# One file with a half for each kind of Mac. macOS runs the half that fits.
blood build eave.main --target macos-arm64 -o "$work/arm"
blood build eave.main --target macos-x64 -o "$work/intel"
lipo -create "$work/arm" "$work/intel" -output "$new/Contents/MacOS/eave"
strip -x "$new/Contents/MacOS/eave"
cp Info.plist "$new/Contents/Info.plist"
# The helper that looks for a newer version, so that Eave itself never goes online.
helper="$new/Contents/Helpers/Updates.app"
mkdir -p "$helper/Contents/MacOS"
clang -arch arm64 -arch x86_64 -std=c23 -fobjc-arc -O2 -Wall -Wextra -mmacosx-version-min=15.0 -framework Foundation native/updates_mac.m -o "$helper/Contents/MacOS/eave-updates"
strip -x "$helper/Contents/MacOS/eave-updates"
cp native/updates.plist "$helper/Contents/Info.plist"
for about in "$new/Contents/Info.plist" "$helper/Contents/Info.plist"; do
    plutil -replace CFBundleShortVersionString -string "$(./version.sh)" "$about"
    plutil -replace CFBundleVersion -string "$(./version.sh number)" "$about"
done
cp icon/built/Assets.car icon/built/AppIcon.icns "$new/Contents/Resources/"
cp LICENSE "$new/Contents/Resources/LICENSE.txt"
cp "$HOME/.blood/default/THIRD-PARTY-NOTICES.md" "$HOME/.blood/default/UNICODE-LICENSE.txt" "$new/Contents/Resources/"
id=${SIGN_ID:-$(security find-identity -p codesigning | awk '/"Edgeglide Signing"/ {print $2; exit}')}
codesign --force --options runtime --sign "${id:--}" "$helper"
codesign --force --options runtime --sign "${id:--}" "$new"
codesign --verify --strict --deep "$new"
rm -rf "$app"
mv "$new" "$app"
echo "built $app, version $(./version.sh)"
