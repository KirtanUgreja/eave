#!/bin/sh
# Runs every test: the Blood ones, and the native ones beside them.
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/.blood/bin:$PATH"
work=$(mktemp -d)
trap 'rm -rf "$work"; rmdir /private/tmp/edgeglide-test-?????? 2>/dev/null || true' EXIT
(
  clang -std=c23 -fobjc-arc -Wall -Wextra -fsanitize=address,undefined -g native/edge_mac_test.m -o "$work/native" \
    -framework AppKit -framework ApplicationServices -framework IOKit -framework ServiceManagement -framework UniformTypeIdentifiers
  "$work/native"
) &
native=$!
status=0
blood test || status=1
wait $native || status=1
exit $status
