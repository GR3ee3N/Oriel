#!/usr/bin/env bash
# Install a built add-on and the box tools on a box, and enable the add-on in
# Kodi. The tools go to /storage/oriel-app/tools.
#
#     BOX=root@YOUR_BOX_ADDRESS tools/deploy.sh [app]
#
# The app is a folder in apps/, or oriel by default.
#
# A running copy keeps its old build until it's exited and opened again.
set -euo pipefail
cd "$(dirname "$0")/.."
BOX=${BOX:?set BOX to the SSH destination, e.g. root@YOUR_BOX_ADDRESS}
APP=${1:-oriel}
[[ -f apps/$APP/addon/addon.xml ]] || { echo "unknown app: $APP; pass a folder in apps/" >&2; exit 2; }
ID=script.oriel.$APP
rsync -rlc --delete ".cache/out/$ID/" "$BOX:/storage/.kodi/addons/$ID/"
ssh "$BOX" "mkdir -p /storage/oriel-app/tools"
rsync -rlc --exclude __pycache__ tools/box/ "$BOX:/storage/oriel-app/tools/"
ssh "$BOX" "kodi-send --action=UpdateLocalAddons >/dev/null; python3 /storage/oriel-app/tools/kodirpc.py --enable $ID"
