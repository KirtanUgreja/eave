# Wine with a software GPU and a virtual screen: a quick look at the Windows build without Windows.
FROM --platform=linux/amd64 debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates wine wine64 libvkd3d1 \
    mesa-vulkan-drivers vulkan-tools xvfb xauth xdotool imagemagick fonts-noto-core fonts-dejavu-core && rm -rf /var/lib/apt/lists/*
ENV WINEDEBUG=-all WINEARCH=win64 DISPLAY=:7
