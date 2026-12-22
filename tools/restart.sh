#!/usr/bin/env bash
# Exit an app on a box if it's running and open it again.
#
#     BOX=root@YOUR_BOX_ADDRESS tools/restart.sh [app]
#
# The app is a folder in apps/, or oriel by default.
set -euo pipefail
cd "$(dirname "$0")/.."
BOX=${BOX:?set BOX to the SSH destination, e.g. root@YOUR_BOX_ADDRESS}
APP=${1:-oriel}
[[ -f apps/$APP/addon/addon.xml ]] || { echo "unknown app: $APP; pass a folder in apps/" >&2; exit 2; }
ID=script.oriel.$APP
ssh "$BOX" "cd /storage/oriel-app/tools && python3 -c 'import boxapp; boxapp.close_app()' &&
python3 /storage/oriel-app/tools/kodirpc.py Addons.ExecuteAddon '{\"addonid\":\"$ID\"}' >/dev/null"
