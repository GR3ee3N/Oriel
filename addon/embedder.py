"""Run the Flutter embedder and capture its output in shell.log with URL
tokens redacted. SIGTERM ends it.
"""
import os
import re
import signal
import subprocess
import threading
import time

TOKEN = re.compile(r"([\w-]*token(?:=|%3D))[^&\s\"'#]+", re.IGNORECASE)
NAME = "oriel-app"
ADDON = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BIN = os.path.join(ADDON, "bin")
EMBEDDER = os.path.join(BIN, NAME)
APP = os.path.join(ADDON, "app")
# The embedder's exit status when the display add-on goes away.
DISPLAY_GONE = 4


def kill_strays(log):
    """Remove orphaned embedder processes before starting another."""
    for pid in os.listdir("/proc"):
        try:
            with open(f"/proc/{pid}/comm") as f:
                if f.read().strip() != NAME:
                    continue
            os.kill(int(pid), signal.SIGKILL)
            log("killed a stray", NAME, "pid", pid)
        except (OSError, ValueError):
            pass


class Embedder:
    def __init__(self, log_path, on_exit, log):
        self.log_path = log_path
        self.on_exit = on_exit
        self.log = log
        self.process = None

    def start(self, link, data_dir, env, append_log=False):
        """Start the app, which connects to the add-on at the socket link and
        keeps its saved settings in data_dir."""
        kill_strays(self.log)
        # Restore executable permissions lost during Kodi ZIP installation.
        if not os.access(EMBEDDER, os.X_OK):
            os.chmod(EMBEDDER, 0o755)
        self.log_mode = "a" if append_log else "w"
        # Keep Kodi's library and Python paths out of the embedder.
        env = {
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": "/storage",
            "XDG_RUNTIME_DIR": "/var/run",
            "LD_LIBRARY_PATH": BIN,
            "SSL_CERT_FILE": "/etc/ssl/cert.pem",
            "ORIEL_LINK": link,
            "ORIEL_DATA": data_dir,
            "ORIEL_STATS": "0",
            **env,
        }
        self.process = subprocess.Popen(
            [EMBEDDER, APP], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env,
            start_new_session=True)
        threading.Thread(target=self.read, name="oriel-app-out", daemon=True).start()
        self.log("flutter started, pid", self.process.pid)

    def read(self):
        with open(self.log_path, self.log_mode, buffering=1, encoding="utf-8") as out:
            for raw in self.process.stdout:
                line = TOKEN.sub(r"\1…", raw.decode("utf-8", "replace").rstrip())
                out.write(f"{time.monotonic():.6f} {line}\n")
        self.on_exit(self.process.wait())

    def stop(self):
        if not self.process:
            return
        try:
            self.process.terminate()
            self.process.wait(3)
        except subprocess.TimeoutExpired:
            self.log("flutter did not quit; killing it")
            try:
                os.killpg(self.process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            self.process.wait()
            kill_strays(self.log)
