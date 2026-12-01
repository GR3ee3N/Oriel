#!/usr/bin/env bash
# Unpack the display add-on's protocol crate into .cache/display/protocol for
# the embedder, from the display add-on release VERSION names. The archive is
# downloaded once and checked against the digest the release lists. With
# DISPLAY_DEV set to a protocol crate folder, such as oriel-display's
# .cache/runtime/protocol, it copies that one instead.
#
#     tools/protocol.sh VERSION
set -euo pipefail
cd "$(dirname "$0")/.."
[ "$#" = 1 ] || { echo "usage: tools/protocol.sh VERSION" >&2; exit 2; }
DISPLAY_VERSION=$1
PROTOCOL=.cache/display/oriel-display-$DISPLAY_VERSION-protocol.tar.xz
if [ -z "${DISPLAY_DEV:-}" ] && [ ! -f "$PROTOCOL" ]; then
  mkdir -p .cache/display
  RELEASE=https://github.com/GR3ee3N/oriel-display/releases/download/v$DISPLAY_VERSION
  curl -fsSL "$RELEASE/${PROTOCOL##*/}" -o "$PROTOCOL.part"
  WANT=$(curl -fsSL "$RELEASE/${PROTOCOL##*/}.sha256" | cut -d' ' -f1)
  if command -v sha256sum >/dev/null; then HAVE=$(sha256sum "$PROTOCOL.part"); else HAVE=$(shasum -a 256 "$PROTOCOL.part"); fi
  HAVE=${HAVE%% *}
  [ "$WANT" = "$HAVE" ] || { echo "${PROTOCOL##*/}: digest $HAVE, the release lists $WANT" >&2; exit 1; }
  mv "$PROTOCOL.part" "$PROTOCOL"
fi
rm -rf .cache/display/protocol
if [ -n "${DISPLAY_DEV:-}" ]; then
  cp -R "$DISPLAY_DEV" .cache/display/protocol
else
  tar xJf "$PROTOCOL" -C .cache/display
fi

