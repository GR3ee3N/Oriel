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
# Rebuild only when the image is missing or Dockerfile changed; Docker's
# containerd snapshotter can take minutes re-exporting cached layers.
image=oriel-build
hash=$(sha256sum Dockerfile 2>/dev/null || shasum -a 256 Dockerfile)
hash=${hash%% *}
current=$(docker image inspect -f '{{if .Config.Labels}}{{index .Config.Labels "oriel.dockerfile"}}{{end}}' "$image" 2>/dev/null || true)
if [[ $current != "$hash" ]]; then
  docker build -q --label "oriel.dockerfile=$hash" -t "$image" . >/dev/null
fi
exec docker run --rm -v "$PWD:/work" -w /work --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -e PUB_CACHE=/work/.cache/pub -e RUSTUP_HOME=/work/.cache/rustup -e CARGO_HOME=/work/.cache/cargo \
  -e CARGO_TARGET_DIR=/work/.cache/embedder "$image" "$@"
