#!/usr/bin/env bash
# Download the Flutter engines the build links into .cache/engine/, for the
# engine version of the build container's Flutter.
#
#     tools/engine.sh
#
# Google publishes only the debug (JIT) engine for arm64 embedders; it goes
# in .cache/engine/ with flutter_embedder.h. The release & profile engines, and
# the gen_snapshot that compiles for them on this machine's CPU, come from
# flutter-pi's CI (github.com/ardera/flutter-ci) and go in .cache/engine/<mode>/, each checked against the sha256 digest
# GitHub lists for it.
set -euo pipefail
cd "$(dirname "$0")/.."
# The script expands in the container.
# shellcheck disable=SC2016
tools/container.sh bash -euo pipefail -c '
  V=$(cat /opt/flutter/bin/internal/engine.version)
  TMP=$(mktemp -d)
  echo "engine $V"
  curl -fsSL "https://storage.googleapis.com/flutter_infra_release/flutter/$V/linux-arm64/linux-arm64-embedder.zip" -o "$TMP/embedder.zip"
  unzip -q "$TMP/embedder.zip" -d "$TMP/debug"
  CI=https://github.com/ardera/flutter-ci/releases/download/engine%2F$V
  curl -fsSL "https://api.github.com/repos/ardera/flutter-ci/releases/tags/engine/$V" -o "$TMP/release.json"
  # gen_snapshot runs in the container and compiles for the box.
  case $(uname -m) in aarch64) HOST=ARM64 ;; x86_64) HOST=X64 ;; *) echo "no gen_snapshot for $(uname -m)" >&2; exit 1 ;; esac
  for MODE in release profile; do
    mkdir -p "$TMP/$MODE"
    for NAME in engine-aarch64-generic-$MODE gen-snapshot-Linux-$HOST-aarch64-generic-$MODE; do
      curl -fsSL "$CI/$NAME.tar.xz" -o "$TMP/$NAME.tar.xz"
      WANT=$(python3 -c "import json, sys; print(next(a[\"digest\"] for a in json.load(open(sys.argv[1]))[\"assets\"] if a[\"name\"] == sys.argv[2]))" "$TMP/release.json" "$NAME.tar.xz")
      HAVE=sha256:$(sha256sum "$TMP/$NAME.tar.xz" | cut -d" " -f1)
      [ "$WANT" = "$HAVE" ] || { echo "$NAME.tar.xz: digest $HAVE, GitHub lists $WANT" >&2; exit 1; }
      tar xJf "$TMP/$NAME.tar.xz" -C "$TMP/$MODE"
    done
  done
  OUT=.cache/engine
  rm -rf "$OUT" && mkdir -p "$OUT/release" "$OUT/profile"
  cp "$TMP/debug/libflutter_engine.so" "$TMP/debug/flutter_embedder.h" "$OUT/"
  for MODE in release profile; do cp "$TMP/$MODE/libflutter_engine.so" "$TMP/$MODE/gen_snapshot" "$OUT/$MODE/"; done
  rm -rf "$TMP"
  find "$OUT" -type f | sort | xargs sha256sum
'
