"""The running app on a box: its files, its process and remote keys. For the tools in this folder."""
import os
import socket
import time
from pathlib import Path

import kodirpc

KODI_HOME = 10000
ADDONS = Path("/storage/.kodi/addons")
ADDON_DATA = Path("/storage/.kodi/userdata/addon_data")
SOCKET = "/run/oriel-app/app.sock"
EMBEDDER = "oriel-app"
BENCH_LOCK = Path("/run/oriel-app-bench/lock")
KEYS = {
    "up": "Input.Up", "down": "Input.Down", "left": "Input.Left", "right": "Input.Right",
    "select": "Input.Select", "back": "Input.Back", "info": "Input.Info", "menu": "Input.ContextMenu",
}


class BoxError(RuntimeError):
    pass


class Kodi(kodirpc.Kodi):
    def key(self, name):
        """Send a remote key and return the CLOCK_MONOTONIC time it left."""
        t = time.monotonic()
        self.call(KEYS[name])
        return t

    def window(self):
        return self.call("GUI.GetProperties", {"properties": ["currentwindow"]})["currentwindow"]["id"]

    def version(self, addon):
        try:
            details = self.call("Addons.GetAddonDetails", {"addonid": addon, "properties": ["version"]})
        except RuntimeError:
            return None
        return details["addon"]["version"]


def read(path, default=None):
    try:
        return Path(path).read_text(errors="replace").strip()
    except OSError:
        return default


def processes():
    """Map pid to command name for every process."""
    found = {}
    for path in Path("/proc").glob("[0-9]*"):
        name = read(path / "comm")
        if name:
            found[int(path.name)] = name
    return found


def app_running():
    return os.path.exists(SOCKET) or EMBEDDER in processes().values()


def close_app(timeout=20):
    """Exit the running app through its socket; the display add-on serves one app at a time."""
    if not app_running():
        return
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(SOCKET)
            s.sendall(b'{"cmd": "exit"}\n')
    except OSError:
        if EMBEDDER not in processes().values():
            return  # An app that was killed leaves its socket behind.
    deadline = time.monotonic() + timeout
    while app_running():
        if time.monotonic() > deadline:
            raise BoxError("the app did not close; exit it and run again")
        time.sleep(0.25)
