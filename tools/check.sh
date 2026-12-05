#!/bin/bash
# Check the tools, the add-on's Python, the embedder's Rust and the Dart code.
# Run it before committing; tools/release.sh runs it too. Needs Docker and
# ShellCheck.
#
#     tools/check.sh
#
# Playback, remote keys and the display need testing on a box.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# = 0 ]] || { echo "usage: tools/check.sh" >&2; exit 2; }
shellcheck -x -e SC2029 tools/*.sh
find addon tools tests -name '*.py' -exec python3 -B -c '
import pathlib, sys
for path in sys.argv[1:]:
    compile(pathlib.Path(path).read_bytes(), path, "exec")
' {} +
python3 -B -m unittest discover -s tests
tools/protocol.sh "$(sed -n 's/^DISPLAY_VERSION=//p' tools/build.sh)"
tools/container.sh bash -euo pipefail -c '
  tools/bindgen.sh .cache/flutter-bindings.rs
  cmp -s .cache/flutter-bindings.rs embedder/src/flutter/bindings.rs \
    || { echo "embedder/src/flutter/bindings.rs differs from the engine'"'"'s header; run tools/bindgen.sh" >&2; exit 1; }
  (cd embedder && cargo fmt --check && FLUTTER_ENGINE_DIR=/work/.cache/engine/release cargo clippy --locked --release -- -D warnings)
  flutter pub get >/dev/null
  flutter analyze packages backends apps tests/flutter
  flutter test --no-pub tests/flutter'
