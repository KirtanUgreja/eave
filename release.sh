#!/bin/sh
# Builds the two files a GitHub release needs, in dist/: Edgeglide.zip and its checksum.
set -eu
cd "$(dirname "$0")"
security find-identity -p codesigning | grep -q '"Edgeglide Signing"' || { echo "release.sh: the Edgeglide Signing certificate is not in this keychain" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
./bundle.sh "$work/Edgeglide.app"
mkdir -p dist
rm -f dist/Edgeglide.zip dist/Edgeglide.zip.sha256
ditto -c -k --norsrc --keepParent "$work/Edgeglide.app" dist/Edgeglide.zip
(cd dist && shasum -a 256 Edgeglide.zip > Edgeglide.zip.sha256 && cat Edgeglide.zip.sha256)
