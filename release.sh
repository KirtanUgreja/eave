#!/bin/sh
# Builds the two files a GitHub release needs, in dist/: Eave.zip and its checksum.
set -eu
cd "$(dirname "$0")"
security find-identity -p codesigning | grep -q '"Edgeglide Signing"' || { echo "release.sh: the Edgeglide Signing certificate is not in this keychain" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
./bundle.sh "$work/Eave.app"
mkdir -p dist
rm -f dist/Eave.zip dist/Eave.zip.sha256
ditto -c -k --norsrc --keepParent "$work/Eave.app" dist/Eave.zip
(cd dist && shasum -a 256 Eave.zip > Eave.zip.sha256 && cat Eave.zip.sha256)
