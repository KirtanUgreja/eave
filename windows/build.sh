#!/bin/sh
# Builds Eave for Windows in Docker, into dist/windows: Eave.exe, and a build that takes pretend touches with
# the two programs that test it. Needs the image of build.Dockerfile, which says how to make it.
set -eu
cd "$(dirname "$0")/.."
docker image inspect eave-win-build >/dev/null 2>&1 || { echo "First build the image: see the top of windows/build.Dockerfile" >&2; exit 1; }
mkdir -p dist/windows
# The container works on a copy, so that nothing of it lands among the sources.
docker run --rm -v "$PWD:/from:ro" -v "$PWD/dist/windows:/out" -v eave-win-cache:/root/.cache eave-win-build sh -euc '
    for to in /app /test; do mkdir $to; (cd /from; cp -r ./*.blood package.lock native icon $to); done
    sed -i "s/\"-D_UNICODE\"\]/\"-D_UNICODE\", \"-DEAVE_TEST_TOUCH\"]/" /test/package.blood
    grep -q EAVE_TEST_TOUCH /test/package.blood
    cd /app
    (cd /test && blood build eave.main --target windows-x64 -o /out/eave-test.exe) & test=$!
    (for f in edge_win_test:native-test touch_win:touch; do
        clang --target=x86_64-pc-windows-msvc -fuse-ld=lld -std=c23 -O1 -Wall -Wextra -DUNICODE -D_UNICODE native/${f%:*}.c -luser32 -o /out/${f#*:}.exe || exit 1
    done) & native=$!
    blood build eave.main --target windows-x64 -o /out/Eave.exe
    wait $test
    wait $native
'
ls -l dist/windows/*.exe
