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
# The add-on removes its socket once it has closed.
ssh "$BOX" "python3 -c 'import os, socket, time
path = \"/run/oriel-app/app.sock\"
try:
    s = socket.socket(socket.AF_UNIX)
    s.connect(path)
    s.sendall(b\"{\\\"cmd\\\": \\\"exit\\\"}\\n\")
    s.close()
except OSError:
    path = None  # Nothing is running.
for _ in range(40):
    if not path or not os.path.exists(path):
        break
    time.sleep(0.25)'
for i in \$(seq 40); do pidof oriel-app >/dev/null || break; sleep 0.25; done
python3 /storage/oriel-app/tools/kodirpc.py Addons.ExecuteAddon '{\"addonid\":\"$ID\"}' >/dev/null"
