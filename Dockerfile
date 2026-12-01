# Build environment: Debian for this machine's CPU, building for the box's
# arm64. Flutter for the app, rustup & bindgen for the embedder, and Debian's
# Noto fonts with the tools that cut them for tools/fonts.py. rustup installs
# the toolchain that embedder/rust-toolchain.toml pins; on x86_64, cargo links
# the embedder with Debian's arm64 cross compiler.
FROM debian:trixie
RUN apt-get update && apt-get install -y --no-install-recommends \
      bindgen build-essential ca-certificates clang curl git rustup unzip xz-utils python3 \
    && if [ "$(dpkg --print-architecture)" != arm64 ]; then \
         apt-get install -y --no-install-recommends gcc-aarch64-linux-gnu libc6-dev-arm64-cross; fi \
    && rm -rf /var/lib/apt/lists/*
ENV CARGO_BUILD_TARGET=aarch64-unknown-linux-gnu CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
ARG FLUTTER_VERSION=3.50.1
RUN git clone --depth 1 --branch ${FLUTTER_VERSION} https://github.com/flutter/flutter.git /opt/flutter \
    && git config --system --add safe.directory '*'
ENV PATH=/opt/flutter/bin:$PATH FLUTTER_SUPPRESS_ANALYTICS=true
# tools/container.sh runs as the calling user, who needs to write Flutter's cache.
RUN flutter config --no-analytics --no-cli-animations \
    && flutter precache --no-android --no-ios --linux \
    && flutter --version \
    && chmod -R a+rwX /opt/flutter
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3-fonttools libharfbuzz-bin fonts-noto-color-emoji fonts-noto-core fonts-noto-cjk \
    && rm -rf /var/lib/apt/lists/*
