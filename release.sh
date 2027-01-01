#!/bin/sh
# Builds what a GitHub release needs, in dist/: Eave.dmg for people, and Eave.zip with its checksum for
# install.sh and for updates.
# Publishing them is what tells people about the new version, so each release needs one of its own.
set -eu
cd "$(dirname "$0")"
security find-identity -p codesigning | grep -q '"Edgeglide Signing"' || { echo "release.sh: the Edgeglide Signing certificate is not in this keychain" >&2; exit 1; }
version=$(./version.sh)
[ -z "$(git ls-remote --tags origin "v$version")" ] || { echo "release.sh: $version is already released. Raise it: ./version.sh patch (or minor, or major)" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
./bundle.sh "$work/Eave.app"
mkdir -p dist
rm -f dist/Eave.dmg dist/Eave.zip dist/Eave.zip.sha256
ditto -c -k --norsrc --keepParent "$work/Eave.app" dist/Eave.zip
./dmg.sh "$work/Eave.app" dist/Eave.dmg
(cd dist && shasum -a 256 Eave.zip > Eave.zip.sha256 && cat Eave.zip.sha256)
echo "Once this version is pushed, publish it with:"
echo "  gh release create v$version dist/Eave.dmg dist/Eave.zip dist/Eave.zip.sha256 --title 'Eave $version' --generate-notes"
