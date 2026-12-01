#!/usr/bin/env bash
# Run a command in the build container, with the repository at /work.
#
#     tools/container.sh <command> [args...]
#
# Docker builds the container from the Dockerfile for this machine's CPU,
# arm64 or x86_64; either way it builds for the box's arm64. It runs as the
# calling user, so what it writes into the repository stays theirs, and keeps
# the pub, Rust and embedder caches in .cache/.
set -euo pipefail
cd "$(dirname "$0")/.."
docker build -q -t oriel-build . >/dev/null
exec docker run --rm -v "$PWD:/work" -w /work --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -e PUB_CACHE=/work/.cache/pub -e RUSTUP_HOME=/work/.cache/rustup -e CARGO_HOME=/work/.cache/cargo \
  -e CARGO_TARGET_DIR=/work/.cache/embedder oriel-build "$@"
