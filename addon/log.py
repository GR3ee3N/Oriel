"""Write app.log with monotonic timestamps, rotation and token redaction."""
import os
import re
import threading
import time

MAX_BYTES = 2 * 1024 * 1024

TOKEN = re.compile(
    r"([\w-]*(?:token|api[_-]?key)(?:=|%3D)[\"']?)[^&\s\"'#,;]+"
    r"|(Bearer\s+)[^\s\"',;]+"
    r"|([?&](?:pin|pw|password|st)(?:=|%3D))[^&\s\"'#,;]+",
    re.IGNORECASE,
)

_lock = threading.Lock()
log_file = None
_log_path = None
_backup_path = None
_max_bytes = MAX_BYTES
_written = 0

# Whether debug() writes: the app's Debug logging setting, ORIEL_DEBUG_LOG=1, or ORIEL_DEV_LOG=1.
debugging = False
# Whether dev() writes: ORIEL_DEV_LOG=1 in env.json (for active debugging, box tests & benchmarks).
dev_debugging = False


def redact(line):
    return TOKEN.sub(lambda m: f"{m.group(1) or m.group(2) or m.group(3)}…", line)


def _backup_for(path):
    root, ext = os.path.splitext(path)
    return f"{root}.old{ext}" if ext else f"{path}.old"


def _rotate_locked():
    global log_file, _written
    if log_file:
        log_file.close()
        log_file = None
    if _log_path and _backup_path:
        try:
            if os.path.getsize(_log_path) > 0:
                os.replace(_log_path, _backup_path)
        except OSError:
            pass
        # Specify UTF-8 because Kodi's Python locale is ASCII.
        log_file = open(_log_path, "w", encoding="utf-8")
        _written = 0


def open_log(path, max_bytes=MAX_BYTES):
    global log_file, _log_path, _backup_path, _max_bytes, _written
    with _lock:
        if log_file:
            log_file.close()
            log_file = None
        _log_path = path
        _backup_path = _backup_for(path)
        _max_bytes = max_bytes
        _written = 0
        _rotate_locked()


def close_log():
    global log_file, _log_path, _backup_path, _written
    with _lock:
        if log_file:
            log_file.close()
            log_file = None
        _log_path = None
        _backup_path = None
        _written = 0


def write_raw(line):
    """Write one pre-formatted line with a monotonic timestamp and redaction."""
    global _written
    with _lock:
        if not log_file:
            return
        entry = f"{time.monotonic():.6f} {redact(line)}\n"
        size = len(entry.encode("utf-8"))
        if _max_bytes and _written > 0 and _written + size > _max_bytes:
            _rotate_locked()
        log_file.write(entry)
        log_file.flush()
        _written += size


def log(*args):
    write_raw("addon: " + " ".join(str(a) for a in args))


def set_debug(on):
    global debugging
    debugging = on


def set_dev(on):
    global dev_debugging
    dev_debugging = on


def debug(*args):
    """Log a diagnostic line while Debug logging, ORIEL_DEBUG_LOG=1 or ORIEL_DEV_LOG=1 is on."""
    if debugging or dev_debugging:
        log(*args)


def dev(*args):
    """Log a dev/benchmark line while ORIEL_DEV_LOG=1 is on."""
    if dev_debugging:
        log(*args)
