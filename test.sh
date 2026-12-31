#!/bin/sh
# Runs every test: the Blood ones, the native ones beside them, and whether a change raised the version.
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
(
  flags="-std=c23 -fobjc-arc -Wall -Wextra -fsanitize=address,undefined -g"
  mkdir "$work/a" "$work/b"
  clang $flags native/edge_mac_test.m -o "$work/native" \
    -framework AppKit -framework ApplicationServices -framework IOKit -framework Security -framework ServiceManagement -framework UniformTypeIdentifiers
  clang $flags native/updates_mac_test.m -o "$work/helper" -framework Foundation
  "$work/native" "$work/a"
  "$work/helper" "$work/b"
) &
native=$!
status=0
./version.sh check || status=1
blood test || status=1
wait $native || status=1
exit $status
