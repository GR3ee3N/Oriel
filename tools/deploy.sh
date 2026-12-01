#!/usr/bin/env bash
# Install a built add-on and the box tools on a box, and enable the add-on in
# Kodi. The tools go to /storage/oriel-app/tools.
#
#     BOX=root@YOUR_BOX_ADDRESS tools/deploy.sh [oriel|dormer|cupola]
#
# A running copy keeps its old build until it's exited and opened again.
set -euo pipefail
cd "$(dirname "$0")/.."
BOX=${BOX:?set BOX to the SSH destination, e.g. root@YOUR_BOX_ADDRESS}
APP=${1:-oriel}
case $APP in
  oriel|dormer|cupola) ID=script.oriel.$APP ;;
  *) echo "unknown app: $APP" >&2; exit 2 ;;
esac
rsync -rlc --delete ".cache/out/$ID/" "$BOX:/storage/.kodi/addons/$ID/"
ssh "$BOX" "mkdir -p /storage/oriel-app/tools"
rsync -rlc --exclude __pycache__ tools/box/ "$BOX:/storage/oriel-app/tools/"
ssh "$BOX" "kodi-send --action=UpdateLocalAddons >/dev/null; python3 /storage/oriel-app/tools/kodirpc.py --enable $ID"
