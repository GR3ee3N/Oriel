"""Write addon.log with the monotonic timestamps shell.log uses."""
import threading
import time

_lock = threading.Lock()
log_file = None
# Whether debug() writes: the app's Debug logging setting, or
# ORIEL_DEBUG_LOG=1 in env.json.
debugging = False


def open_log(path):
    global log_file
    with _lock:
        # Specify UTF-8 because Kodi's Python locale is ASCII.
        log_file = open(path, "w", encoding="utf-8")


def close_log():
    global log_file
    with _lock:
        if log_file:
            log_file.close()
            log_file = None


def log(*args):
    with _lock:
        if not log_file:
            return
        line = " ".join(str(a) for a in args)
        log_file.write(f"{time.monotonic():.6f} {line}\n")
        log_file.flush()


def set_debug(on):
    global debugging
    debugging = on


def debug(*args):
    """Log a line written for every key, while debug logging is on."""
    if debugging:
        log(*args)
