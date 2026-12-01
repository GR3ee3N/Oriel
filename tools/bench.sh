#!/usr/bin/env bash
# Benchmark an app on $BOX & copy the report into .cache/bench/<time>.
# Runs tools/box/bench/bench.py on the box with the scenario in bench.json
# beside it; --scenario /storage/oriel-app/tools/bench/scroll.json picks
# another. Options go to bench.py run, such as --repeat 3, --case row-right
# or --label "what changed". The box must be idle at Kodi's Home screen,
# with the app signing in automatically as the Plex profile named by --profile.
#
#     BOX=root@YOUR_BOX_ADDRESS tools/bench.sh --profile "YOUR_PROFILE" [options]
#     BOX=... tools/bench.sh --list          print the cases --case accepts
#     BOX=... tools/bench.sh fetch           copy the box's newest finished report
#     BOX=... tools/bench.sh stop            end the box's running benchmark
#     tools/bench.sh compare BASE NEW        compare two report folders; exit 3 if worse
#
# A run continues on the box if this script's connection drops; fetch its
# report when it's done.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST=.cache/bench
TOOLS=/storage/oriel-app/tools
BENCH="python3 $TOOLS/bench/bench.py"
report() { [ -d "$1" ] && echo "$1/report.json" || echo "$1"; }

if [ "${1:-}" = compare ]; then
  [ "$#" -eq 3 ] || { echo "usage: tools/bench.sh compare BASE NEW" >&2; exit 2; }
  exec python3 tools/box/bench/bench.py compare "$(report "$2")" "$(report "$3")"
fi

BOX=${BOX:?set BOX to the SSH destination, e.g. root@YOUR_BOX_ADDRESS}
ssh "$BOX" "mkdir -p $TOOLS"
rsync -rlc --exclude __pycache__ tools/box/ "$BOX:$TOOLS/"

fetch() {
  mkdir -p "$DEST"
  rsync -rt "$BOX:$1/" "$DEST/$(basename "$1")/"
  cat "$DEST/$(basename "$1")/report.md"
  echo "report: $DEST/$(basename "$1")"
}

case "${1:-}" in
  fetch) fetch "$(ssh "$BOX" "$BENCH latest")"; exit ;;
  stop) exec ssh "$BOX" "$BENCH stop" ;;
  --list) exec ssh "$BOX" "$BENCH run --list" ;;
esac
quoted=
for arg in "$@"; do
  quoted="$quoted '$(printf %s "$arg" | sed "s/'/'\\\\''/g")'"
done
out=$(ssh "$BOX" "$BENCH run$quoted" | tail -1)
fetch "$out"
