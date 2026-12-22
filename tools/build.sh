#!/usr/bin/env bash
# Build an app's Kodi add-on for the box in the build container
# (tools/container.sh), on macOS or Linux.
#
#     tools/build.sh [app] [release|profile|debug]
#
# The app is a folder in apps/, or oriel by default.
#
# With FONTS_URL set to the folder the font ZIP will be downloaded from, it
# also builds the extra fonts (tools/fonts.py) into .cache/fonts/ and lets the
# add-on offer them.
#
# The embedder takes the display add-on's wire format from the protocol crate
# published with the display add-on release that DISPLAY_VERSION names
# (tools/protocol.sh).
#
# The add-on's version is the one in the workspace's pubspec.yaml, shared by
# every app.
#
# Output: .cache/out/<addon id>/, ready to copy to a box's addons folder. It
# holds the embedder and engine in bin/, the app bundle in app/, and the
# add-on's Python modules in lib/.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=${1:-oriel}
MODE=${2:-release}
# The oldest display add-on the apps run on; tools/release.sh reads it too.
DISPLAY_VERSION=0.1.4
[[ -f apps/$APP/addon/addon.xml ]] || { echo "unknown app: $APP; pass a folder in apps/" >&2; exit 2; }
ID=script.oriel.$APP
VERSION=$(sed -n 's/^version: *//p' pubspec.yaml)
PACKAGE=$(sed -n 's/^name: *//p' "apps/$APP/pubspec.yaml")
OUT=.cache/out/$ID

tools/protocol.sh "$DISPLAY_VERSION"

rm -rf "$OUT" && mkdir -p "$OUT/bin" "$OUT/app" "$OUT/lib" "$OUT/resources"

# The script expands in the container.
# shellcheck disable=SC2016
tools/container.sh env APP="$APP" PACKAGE="$PACKAGE" MODE="$MODE" OUT="$OUT" VERSION="$VERSION" bash -euo pipefail -c '
  ENGINE=.cache/engine
  [ "$MODE" != debug ] && ENGINE=.cache/engine/$MODE
  tools/bindgen.sh .cache/flutter-bindings.rs
  cmp -s .cache/flutter-bindings.rs embedder/src/flutter/bindings.rs \
    || { echo "embedder/src/flutter/bindings.rs differs from the engine'"'"'s header; run tools/bindgen.sh" >&2; exit 1; }
  (cd embedder && FLUTTER_ENGINE_DIR=/work/$ENGINE cargo build --locked --release)
  cp "$CARGO_TARGET_DIR/$CARGO_BUILD_TARGET/release/oriel-app" "$OUT/bin/"
  python3 tools/embedder_licenses.py "$OUT"
  cp "$ENGINE/libflutter_engine.so" "$OUT/bin/"
  # ICU data is the same file for every little-endian CPU; take the host copy.
  HOST=$(dpkg --print-architecture); [ "$HOST" = amd64 ] && HOST=x64
  cp "/opt/flutter/bin/cache/artifacts/engine/linux-$HOST/icudtl.dat" "$OUT/app/"

  flutter pub get >/dev/null
  cd "apps/$APP"
  if [ "$MODE" = debug ]; then
    flutter build bundle --debug --asset-dir build/flutter_assets
  else
    flutter build bundle --release --asset-dir build/flutter_assets
    if [ "$MODE" = release ]; then
      SDK=flutter_patched_sdk_product
      DEFINES="-Ddart.vm.product=true"
    else
      SDK=flutter_patched_sdk
      DEFINES="-Ddart.vm.profile=true -Ddart.vm.product=false"
    fi
    # Compile Dart ahead of time with the gen_snapshot that matches the engine.
    /opt/flutter/bin/cache/dart-sdk/bin/dartaotruntime \
      /opt/flutter/bin/cache/dart-sdk/bin/snapshots/frontend_server_aot.dart.snapshot \
      --sdk-root /opt/flutter/bin/cache/artifacts/engine/common/$SDK/ \
      --target=flutter --aot --tfa $DEFINES -DORIEL_VERSION=$VERSION \
      --packages /work/.dart_tool/package_config.json --output-dill build/app.dill \
      package:$PACKAGE/main.dart
    "/work/$ENGINE/gen_snapshot" --deterministic --snapshot_kind=app-aot-elf --elf=build/app.so build/app.dill
    cp build/app.so "/work/$OUT/app/"
    rm -f build/flutter_assets/kernel_blob.bin
  fi
  cp -r build/flutter_assets "/work/$OUT/app/"
'

# The add-on: its manifest, artwork, Python modules and licenses. Flutter's
# notices cover the engine, Dart and the pub packages; the bundled Inter
# fonts add their own, and LICENSES/ holds the embedder's Rust ones.
cp LICENSE "$OUT/LICENSE.txt"
{ printf 'The embedder (bin/oriel-app) includes the Rust standard library and Rust crates; their licenses are in LICENSES/.\n\n'
  printf 'Inter\n\n'; cat packages/oriel_ui/fonts/LICENSE.txt; printf '\n%s\n' "$(printf -- '-%.0s' {1..80})"
  gunzip -c "$OUT/app/flutter_assets/NOTICES.Z"; } > "$OUT/THIRD-PARTY-NOTICES.txt"
rm "$OUT/app/flutter_assets/NOTICES.Z"
sed -e "s/@VERSION@/$VERSION/" -e "s/@DISPLAY_VERSION@/$DISPLAY_VERSION/" "apps/$APP/addon/addon.xml" > "$OUT/addon.xml"
cp addon/default.py "$OUT/"
cp -R "apps/$APP/addon/resources/." "$OUT/resources/"
find addon -maxdepth 1 -name '*.py' ! -name default.py -exec cp {} "$OUT/lib/" \;
if [ -n "${FONTS_URL:-}" ]; then
  tools/container.sh python3 tools/fonts.py packages/oriel_ui/fonts/InterVariable.ttf .cache/fonts "$OUT/resources/fonts.json" "$FONTS_URL"
fi
du -sh "$OUT"/* | sort -h
