#!/bin/sh
# Tests the Windows build in Docker, under Wine with a pretend screen. Run windows/build.sh first.
# Wine is not Windows: it says whether Eave starts, draws and acts on touches, and little about how it looks.
# Pictures go to dist/windows/shots.
set -eu
cd "$(dirname "$0")/.."
docker image inspect eave-win-wine >/dev/null 2>&1 || docker build --platform linux/amd64 -f windows/wine.Dockerfile -t eave-win-wine windows
mkdir -p dist/windows/shots
docker run --rm --platform linux/amd64 --shm-size 512m -v "$PWD/dist/windows:/win" -v "$PWD/windows:/src:ro" eave-win-wine sh /src/inside.sh
