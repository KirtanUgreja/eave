# Cross-compiles Eave for Windows, from any machine that runs Docker.
# Building this image downloads Microsoft's Windows SDK and C runtime with xwin. That means accepting
# their license (https://go.microsoft.com/fwlink/?LinkId=2086102), so it only goes ahead when told to:
#   docker build --build-arg ACCEPT_MS_LICENSE=yes -f windows/build.Dockerfile -t eave-win-build windows
FROM debian:trixie-slim AS tools
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git clang lld llvm zip && rm -rf /var/lib/apt/lists/*

FROM tools AS sdk
ARG ACCEPT_MS_LICENSE=no
ARG XWIN=0.10.0
RUN set -eu; \
    [ "$ACCEPT_MS_LICENSE" = yes ] || { echo "Pass --build-arg ACCEPT_MS_LICENSE=yes to accept Microsoft's license" >&2; exit 1; }; \
    at=https://github.com/Jake-Shadle/xwin/releases/download/$XWIN; f=xwin-$XWIN-$(uname -m)-unknown-linux-musl; \
    mkdir /tmp/x; cd /tmp/x; curl -fsSLO "$at/$f.tar.gz"; curl -fsSL "$at/$f.tar.gz.sha256" -o sum; \
    echo "$(cut -d' ' -f1 sum)  $f.tar.gz" | sha256sum -c; tar xzf "$f.tar.gz"; \
    "$f/xwin" --accept-license --arch x86_64 splat --output /xwin; rm -rf /tmp/x .xwin-cache

FROM tools AS compiler
ARG BLOOD=0.0.28
RUN set -eu; a=$(uname -m); [ "$a" = aarch64 ] && a=arm64; \
    at=https://github.com/anomalyco/blood/releases/download/v$BLOOD; f=blood-$BLOOD-linux-$a.tar.gz; \
    mkdir -p /tmp/b /opt/blood; cd /tmp/b; curl -fsSLO "$at/$f"; curl -fsSLO "$at/SHA256SUMS.txt"; \
    grep " [*]\{0,1\}$f\$" SHA256SUMS.txt | sha256sum -c; tar xzpf "$f" -C /opt/blood; rm -rf /tmp/b; /opt/blood/blood --version

FROM tools
COPY --from=sdk /xwin /xwin
COPY --from=compiler /opt/blood /opt/blood
ENV PATH=/opt/blood:/usr/lib/llvm-19/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ENV INCLUDE="/xwin/crt/include;/xwin/sdk/include/ucrt;/xwin/sdk/include/um;/xwin/sdk/include/shared;/xwin/sdk/include/winrt"
ENV LIB="/xwin/crt/lib/x86_64;/xwin/sdk/lib/um/x86_64;/xwin/sdk/lib/ucrt/x86_64"
