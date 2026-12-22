#!/usr/bin/env python3
"""Drive an Oriel app on a box. tools/box.sh on the workstation sends this file over and runs it.

Steps, joined by +:

    status                    what the box is doing; changes nothing
    start APP [--env N=V]...  open an app with ORIEL_DEV_LOG on and wait until it's signed in as the profile
    keys KEY...               press keys, waiting for the focus to move after each: up down left right select
                              back info menu playpause 0-9; down*5 repeats, wait:2 pauses 2 s, stop stops playback
    keys --gap SECONDS KEY... press keys at a fixed interval, for timing tests
    goto LABEL KEY            press KEY until the focused label starts with LABEL
    wait PATTERN [SECONDS]    wait for a log line since the step before; "playing" & "browse" name common ones
    seek SECONDS|M:SS|H:MM:SS seek; +30 & -30 are relative, end-20 counts from the end
    stop                      stop playback & wait for the app to come back
    shot NAME                 take a screenshot
    log [PATTERN] [LINES]     the app's log since it opened: notable lines, or those matching a pattern
    kodilog [PATTERN] [LINES] Kodi's log since the app opened: warnings & errors, or lines matching a pattern
    run FILE [ARG...]         run a Python file with this Box object as `box`, once per call
    done                      close the app & put the box back

A step that fails ends the run. `start` refuses to disturb playback, a benchmark, an app opened from
the TV or another session's work; --force overrides that. The settings it changes & a test build are
bind mounts over the installed files, so `done`, a restart or 30 minutes without a step undoes them.
"""
import fcntl
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

from boxapp import (
    ADDON_DATA, ADDONS, BENCH_LOCK, EMBEDDER, KEYS, KODI_HOME, SOCKET, BoxError, Kodi, app_running, close_app,
    processes, read)

ROOT = Path(os.environ.get("ORIEL_BOX_ROOT", "/tmp/oriel-box"))
BUILDS = ROOT / "builds"
SHOTS = ROOT / "shots"
LEASE = ROOT / "lease"  # Holds the session driving the box; its mtime is the last step's.
STATE = ROOT / "state.json"
KODI_LOG = Path("/storage/.kodi/temp/kodi.log")
PREFIX = "script.oriel."
LEASE_SECONDS = 30 * 60
# Another session's work is left alone until it's been quiet this long.
CLAIM_SECONDS = 10 * 60
WAITS = {"playing": "playback A/V started", "browse": "back to browse"}
LINE_WIDTH = 200
# Steps that change nothing, so anyone can run them at any time.
READS = ("status", "log", "kodilog")

ENTRY = re.compile(r"(\d+\.\d+) (.*)")
FOCUS = "dart: focus: "
NOTABLE = re.compile(
    r"dart: (session|notice|playback|signin|users|select|play|open|adopt): |playback (requested|A/V started)|back to browse"
    r"|event ended|refused|failed|cannot|\bdied\b|error|exception|traceback|timeout|-> [45]\d\d\b", re.IGNORECASE)

KODI_PROBLEM = re.compile(r" (warning|error|critical|fatal) <")


def clean(text, width=LINE_WIDTH):
    """Shorten a log line: drop URL queries & long ids, and cut it to width."""
    text = re.sub(r"(https?://[^\s?\"'>]+|\s/[^\s?\"'>]+)\?[^\s\"'>]+", r"\1?…", text)
    text = re.sub(r"\b[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\b|\b[0-9a-f]{20,}\b", "…", text)
    return text if len(text) <= width else text[:width - 1] + "…"


def parse_seconds(text):
    """Read 90, 1:30 or 1:02:03 as seconds."""
    total = 0.0
    for part in text.split(":"):
        total = total * 60 + float(part)
    return total


def expand_keys(names):
    """Expand down*3 to three keys."""
    keys = []
    for name in names:
        name, _, times = name.partition("*")
        keys += [name] * (int(times) if times else 1)
    for key in keys:
        if not (key in KEYS or key in ("playpause", "stop") or re.fullmatch(r"\d|wait:[\d.]+", key)):
            raise BoxError(f"unknown key {key}")
    return keys


def split_steps(args):
    steps = [[]]
    for arg in args:
        if arg == "+":
            steps.append([])
        else:
            steps[-1].append(arg)
    return [s for s in steps if s]


class AppLog:
    """Follow app.log, across the new file each launch starts."""

    def __init__(self, path):
        self.path = path
        self.file = None
        self.partial = b""
        self.entries = []  # (time, text) since the app opened
        self.poll()
        if self.entries and "addon: start " not in self.entries[0][1]:
            # The log rotated during this run, so the older half is in the other file.
            old = self.path.with_name("app.old.log")
            rest, self.entries = self.entries, []
            for line in (read(old) or "").splitlines():
                self.add(line)
            self.entries += rest

    def add(self, line):
        m = ENTRY.fullmatch(line)
        if not m:
            if self.entries:
                t, text = self.entries[-1]
                self.entries[-1] = (t, f"{text}\n{line}")
            return
        if m[2].startswith("addon: start "):
            self.entries = []
        self.entries.append((float(m[1]), m[2]))

    def drain(self):
        *lines, self.partial = (self.partial + self.file.read()).split(b"\n")
        for line in lines:
            self.add(line.decode("utf-8", "replace"))

    def poll(self):
        if self.file:
            self.drain()
        try:
            if self.file and os.fstat(self.file.fileno()).st_ino == os.stat(self.path).st_ino:
                return
            new = open(self.path, "rb")
        except OSError:
            return
        if self.file:
            self.drain()
            self.file.close()
        self.file, self.partial = new, b""
        self.drain()

    def since(self, t):
        return [e for e in self.entries if e[0] >= t]

    def last(self, prefix, since=0.0):
        for t, text in reversed(self.entries):
            if t < since:
                break
            if text.startswith(prefix):
                return t, text[len(prefix):]
        return None, None

    def session(self):
        """The signed-in session as "Profile on Server via address", or None."""
        for _, text in reversed(self.entries):
            if re.match(r"dart: session: .+ on .+ via ", text):
                return text[len("dart: session: "):]
        return None


class Box:
    def __init__(self, profile="", owner=""):
        self.profile = profile
        self.owner = owner
        self.kodi = Kodi()
        self.logs = {}
        state = json.loads(read(STATE) or "{}")
        # Times on the monotonic clock: the last line printed, and the start of the last step `wait` looks back to.
        self.seen = state.get("seen", 0.0)
        self.mark = state.get("mark", 0.0)
        self.kodi_offset = state.get("kodi_offset", 0)

    def save(self):
        ROOT.mkdir(parents=True, exist_ok=True)
        STATE.write_text(json.dumps({"seen": self.seen, "mark": self.mark, "kodi_offset": self.kodi_offset}))

    # ---- what's on the box

    @staticmethod
    def mounts():
        """This tool's bind mounts, newest first."""
        found = [line.split()[1] for line in (read("/proc/mounts") or "").splitlines()]
        return [Path(p) for p in reversed(found)
                if p.startswith((f"{ADDONS}/{PREFIX}", f"{ADDON_DATA}/{PREFIX}"))]

    @staticmethod
    def running():
        """The running app's name, or None."""
        for pid, name in processes().items():
            if name == EMBEDDER:
                m = re.search(rf"{re.escape(PREFIX)}(\w+)/", read(f"/proc/{pid}/cmdline") or "")
                if m:
                    return m[1]
        return None

    def ours(self, app):
        return bool(app) and self.env_path(app) in self.mounts()

    @staticmethod
    def env_path(app):
        return ADDON_DATA / f"{PREFIX}{app}" / "env.json"

    def app(self):
        """The running app, which has to be one that this tool opened."""
        app = self.running()
        if not app:
            raise BoxError("no app is running; use start")
        if not self.ours(app):
            raise BoxError(f"{app} was opened from the TV, so it's left alone; start {app} --force takes over")
        return app

    def log_of(self, app):
        if app not in self.logs:
            self.logs[app] = AppLog(ADDON_DATA / f"{PREFIX}{app}" / "app.log")
        self.logs[app].poll()
        return self.logs[app]

    @property
    def log(self):
        return self.log_of(self.app())

    def focus(self):
        return self.log.last(FOCUS)[1]

    def players(self):
        return self.kodi.call("Player.GetActivePlayers")

    @staticmethod
    def benchmarking():
        try:
            with open(BENCH_LOCK) as f:
                fcntl.flock(f, fcntl.LOCK_SH | fcntl.LOCK_NB)
                return False
        except BlockingIOError:
            return True
        except OSError:
            return False

    def state(self):
        """The add-on's state, as the app gets it."""
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(5)
            s.connect(SOCKET)
            with s.makefile("rb") as lines:
                return json.loads(next(lines))["state"]

    def send(self, cmd, **fields):
        """Send the add-on a command, as the app does, and return its result."""
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(10)
            s.connect(SOCKET)
            s.sendall(json.dumps({"cmd": cmd, "id": "box", **fields}).encode() + b"\n")
            with s.makefile("rb") as lines:
                for line in lines:
                    message = json.loads(line)
                    if message.get("reply") == "box":
                        if "error" in message:
                            raise BoxError(f"{cmd}: {message['error']}")
                        return message.get("result")
        raise BoxError(f"{cmd}: the app closed")

    def until(self, check, timeout, what):
        """Return check()'s first true result."""
        deadline = time.monotonic() + timeout
        while True:
            found = check()
            if found:
                return found
            if time.monotonic() > deadline:
                raise BoxError(f"{what} (waited {timeout:g} s)")
            time.sleep(0.02)

    # ---- output

    def report(self):
        """Print the notable log lines that haven't been printed yet."""
        app = self.running()
        if not self.ours(app):
            return
        previous = None
        for t, text in self.log_of(app).since(self.seen):
            if NOTABLE.search(text) and text != previous:
                print(f"  {t:.2f} {clean(' '.join(text.split()))}")
            previous = text
            self.seen = t + 1e-6
        self.check_session()

    def check_session(self):
        """Close the app when it's signed in as someone other than the test profile."""
        session = self.log.session()
        if self.profile and session and not session.startswith(f"{self.profile} on "):
            self.stop_playback()
            close_app()
            raise BoxError(f"signed in as {clean(session)}, not {self.profile}; closed the app")

    def describe_playback(self):
        if not self.players():
            return "not playing"
        props = self.kodi.call("Player.GetProperties", {"playerid": 1, "properties": [
            "time", "totaltime", "speed", "currentvideostream", "currentaudiostream", "currentsubtitle",
            "subtitleenabled"]})

        def clock(t):
            return f"{t['hours']}:{t['minutes']:02}:{t['seconds']:02}"
        video, audio = props.get("currentvideostream") or {}, props.get("currentaudiostream") or {}
        subtitle = (props.get("currentsubtitle") or {}).get("language") if props.get("subtitleenabled") else None
        return (f"{'playing' if props['speed'] else 'paused'} {clock(props['time'])}/{clock(props['totaltime'])}"
                f" {video.get('codec')} {video.get('width')}x{video.get('height')}"
                f" audio {audio.get('codec')} {audio.get('language') or '?'} subtitles {subtitle or 'off'}")

    # ---- steps

    def do_status(self):
        window = self.kodi.call("GUI.GetProperties", {"properties": ["currentwindow"]})["currentwindow"]
        # Kodi labels add-on windows, from 13000 up, with unrelated texts.
        name = window["label"] if window["id"] < 13000 and window["label"] else window["id"]
        print(f"output {read('/sys/class/display/mode')}, Kodi window {name},"
              f" {self.describe_playback()}")
        app = self.running()
        if app:
            log = self.log_of(app)
            print(f"{app} {self.build(app)}, {'opened by box.sh' if self.ours(app) else 'opened from the TV'},"
                  f" session {clean(log.session() or 'none')}, focus {log.last(FOCUS)[1]}")
        else:
            print("no app running")
        for path in self.mounts():
            if path.name != "env.json" and path.name != f"{PREFIX}{app}":
                print(f"test build of {path.name} still in place")
        if self.benchmarking():
            print("a benchmark is running")
        if LEASE.exists():
            whose = "this session" if read(LEASE) == self.owner else "another session"
            print(f"last driven {time.time() - LEASE.stat().st_mtime:.0f} s ago by {whose}")

    def build(self, app):
        path = ADDONS / f"{PREFIX}{app}"
        m = re.search(r'<addon[^>]*\bversion="([^"]+)"', read(path / "addon.xml") or "")
        return f"{m[1] if m else '?'} ({'test build' if path in self.mounts() else 'installed'})"

    def do_claim(self, *args):
        """Refuse to go on when someone else is using the box; otherwise take it."""
        if "--force" not in args:
            app = self.running()
            if self.benchmarking():
                raise BoxError("a benchmark is running; tools/bench.sh stop ends it")
            if LEASE.exists() and read(LEASE) != self.owner:
                age = time.time() - LEASE.stat().st_mtime
                if age < CLAIM_SECONDS:
                    raise BoxError(f"another session drove this box {age:.0f} s ago; --force takes over")
            if not self.ours(app):
                if app:
                    raise BoxError(f"{app} is open from the TV; --force closes it")
                if self.players():
                    raise BoxError("Kodi is playing; --force stops it")
        self.touch()
        if "--close" in args:
            self.close()

    def touch(self):
        ROOT.mkdir(parents=True, exist_ok=True)
        LEASE.write_text(self.owner)

    def do_start(self, app, *args):
        build, force, env, rest = False, False, {}, list(args)
        while rest:
            arg = rest.pop(0)
            if arg == "--build":
                build = True
            elif arg == "--force":
                force = True
            elif arg == "--env" and rest and "=" in rest[0]:
                name, _, value = rest.pop(0).partition("=")
                env[name] = value
            else:
                raise BoxError(f"start: unknown option {arg}")
        if not self.profile:
            raise BoxError("set PROFILE to the test profile's name")
        addon = f"{PREFIX}{app}"
        if not (ADDONS / addon / "addon.xml").exists():
            raise BoxError(f"{addon} isn't installed; use tools/deploy.sh {app} once")
        self.do_claim(*(["--force"] if force else []))
        self.watch()
        self.close()
        if self.kodi.window() != KODI_HOME:
            self.kodi.call("GUI.ActivateWindow", {"window": "home"})
            self.until(lambda: self.kodi.window() == KODI_HOME, 3, "a Kodi window or dialog stays open over Home")
        if build and ADDONS / addon not in self.mounts():
            mount(BUILDS / addon, ADDONS / addon)
        elif not build and ADDONS / addon in self.mounts():
            unmount(ADDONS / addon)
        self.set_env(app, env)
        self.kodi_offset = KODI_LOG.stat().st_size if KODI_LOG.exists() else 0
        self.logs.pop(app, None)
        self.mark = self.seen = t0 = time.monotonic()
        self.kodi.call("Addons.ExecuteAddon", {"addonid": addon})
        log = self.log_of(app)

        def up():
            log.poll()
            return self.running() and log.since(t0) and log.since(t0)[0]
        try:
            self.until(up, 15, f"{app} didn't open")
            self.sign_in(log, t0)
            self.wait_for_home(log)
        finally:
            print(f"{app} {self.build(app)}")
            self.report()
        print(f"  focus: {self.focus()}")

    def sign_in(self, log, t0):
        """Wait for the session, choosing the test profile in a profile picker."""
        def ready():
            log.poll()
            t, _ = log.last(FOCUS, t0)
            # The first focus comes after the session, so a focus alone is a picker or a sign-in screen.
            return log.session() or t and time.monotonic() - t > 1.5
        self.until(ready, 40, "the app neither signed in nor showed a screen")
        if log.session():
            return
        for key, limit in (("left", 8), ("right", 12)):
            for _ in range(limit):
                before = self.focus()
                if before == self.profile or self.press(key) == before:
                    break
        if self.focus() != self.profile:
            raise BoxError(f"not signed in, and no {self.profile} profile to choose; focus: {self.focus()}")
        self.kodi.key("select")
        self.until(lambda: log.poll() or log.session(), 10, f"chose {self.profile}, but no session; it may want a PIN")

    def wait_for_home(self, log):
        """Wait until the first page has loaded & the welcome screen over it has faded."""
        since = time.monotonic()
        deadline = since + 8

        def loaded():
            log.poll()
            last = max([since, *(t for t, text in log.entries[-20:] if text.startswith(("dart: http: ", FOCUS)))])
            now = time.monotonic()
            return now > deadline or log.last(FOCUS)[0] and now - last > 1
        self.until(loaded, 10, "the first page didn't load")

    def set_env(self, app, env):
        path, copy, base = self.env_path(app), ROOT / f"{app}.env.json", ROOT / f"{app}.base.json"
        if path not in self.mounts():
            existed = path.exists()
            values = json.loads(read(path) or "{}")
            ROOT.mkdir(parents=True, exist_ok=True)
            base.write_text(json.dumps({"existed": existed, "env": values}))
            copy.write_text("{}")
            if not existed:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("{}")
            mount(copy, path)
        values = json.loads(base.read_text())["env"]
        # Write through the mount: replacing the file would leave the old one mounted.
        copy.write_text(json.dumps({**values, "ORIEL_DEV_LOG": "1", **env}))

    def settle(self, log, t, limit, quiet, unmoved=None):
        """Wait until the focus has stayed put for quiet seconds after t; return whether it moved."""
        handled = None
        while True:
            log.poll()
            now = time.monotonic()
            moved, _ = log.last(FOCUS, t)
            if moved:
                if now - moved >= quiet:
                    return True
            elif now - t >= limit:
                return False
            elif unmoved:
                handled = handled or log.last("dart: key: ", t)[0]
                if handled and now - handled >= unmoved:
                    return False
            time.sleep(0.01)

    def press(self, key):
        """Press a key, wait for its effect on the focus & return the focused label."""
        log = self.log
        if key.startswith("wait:"):
            time.sleep(float(key[5:]))
        elif key == "stop":
            self.stop_playback()
        elif key in ("up", "down", "left", "right"):
            self.settle(log, self.kodi.key(key), 0.6, 0.08, unmoved=0.15)
        elif key in KEYS:
            self.settle(log, self.kodi.key(key), 1.5, 0.3)
        else:
            t = time.monotonic()
            self.kodi.call("Input.ExecuteAction", {"action": key if key == "playpause" else f"number{key}"})
            self.settle(log, t, 0.3, 0.08)
        return self.focus()

    def do_keys(self, *names):
        names = list(names)
        if names[:1] == ["--gap"]:
            gap, keys = float(names[1]), expand_keys(names[2:])
            self.app()
            for i, key in enumerate(keys):
                if i:
                    time.sleep(gap)
                if key.startswith("wait:"):
                    time.sleep(float(key[5:]))
                elif key == "stop":
                    self.kodi.call("Player.Stop", {"playerid": 1})
                elif key in KEYS:
                    self.kodi.key(key)
                else:
                    self.kodi.call("Input.ExecuteAction", {"action": key if key == "playpause" else f"number{key}"})
            self.settle(self.log, self.mark, 1.5, 0.5)
            print(f"  focus: {self.focus()}")
            return
        path, last = [], self.focus()
        for key in expand_keys(names):
            focus = self.press(key)
            path.append(f"{key} → {focus}" if focus != last else f"{key} (no move)")
            last = focus
        print("  " + " | ".join(path))

    def do_goto(self, label, key, limit="25"):
        if key not in KEYS:
            raise BoxError(f"unknown key {key}")
        seen, still = [self.focus()], 0
        while not (seen[-1] or "").casefold().startswith(label.casefold()):
            focus = self.press(key)
            still = still + 1 if focus == seen[-1] else 0
            if still == 2 or len(seen) > int(limit):
                raise BoxError(f"goto: no {label!r} going {key}; saw {' | '.join(str(s) for s in seen)}")
            if focus != seen[-1]:
                seen.append(focus)
        print(f"  focus: {seen[-1]}")

    def do_wait(self, pattern, seconds="20"):
        regex = re.compile(WAITS.get(pattern, pattern))
        log = self.log

        def found():
            log.poll()
            return next((e for e in log.since(self.mark) if regex.search(e[1])), None)
        t, text = self.until(found, float(seconds), f"no log line matched {pattern!r}")
        # The next wait looks for something later.
        self.mark = t + 1e-6
        if not NOTABLE.search(text):
            print(f"  {t:.2f} {clean(text)}")

    def do_seek(self, to):
        player = self.state()["player"]
        if to.startswith("end-"):
            target = player["duration"] - parse_seconds(to[4:])
        elif to[0] in "+-":
            target = player["time"] + parse_seconds(to[1:]) * (1 if to[0] == "+" else -1)
        else:
            target = parse_seconds(to)
        target = max(0.0, target)
        self.app()
        self.send("seek-to", seconds=target)

        def there():
            at = self.state()["player"]["time"]
            return target - 3 <= at <= target + 10 or not self.players()
        self.until(there, 10, f"didn't reach {target:g} s")
        print(f"  {self.describe_playback()}")

    def stop_playback(self):
        if not self.players():
            return
        self.kodi.call("Player.Stop", {"playerid": 1})
        self.until(lambda: not self.players(), 10, "Kodi kept playing after Stop")

    def do_stop(self):
        log, t = self.log, time.monotonic()
        if not self.players():
            print("  not playing")
            return
        self.stop_playback()
        self.until(lambda: log.poll() or log.last("addon: back to browse", t)[0], 10, "the app didn't come back")
        self.settle(log, t, 1, 0.3)
        print(f"  focus: {self.focus()}")

    def do_shot(self, name="shot"):
        if not re.fullmatch(r"[\w.-]+", name):
            raise BoxError("shot: use letters, digits, - and _ in the name")
        folder = Path(self.kodi.call("Settings.GetSettingValue", {"setting": "debug.screenshotpath"})["value"]
                      or "/storage/screenshots")
        before = set(folder.glob("*.png"))
        self.kodi.call("Input.ExecuteAction", {"action": "screenshot"})

        def finished():
            for path in set(folder.glob("*.png")) - before:
                with open(path, "rb") as f:
                    f.seek(max(0, path.stat().st_size - 12))
                    if b"IEND" in f.read():
                        return path
            return None
        path = self.until(finished, 15, "Kodi wrote no screenshot")
        dest = SHOTS / os.environ["SHOT_DIR"] if os.environ.get("SHOT_DIR") else SHOTS
        dest.mkdir(parents=True, exist_ok=True)
        shutil.move(path, dest / f"{name}.png")
        print(f"  shot: {name}.png", flush=True)

    def do_log(self, pattern=None, lines="40"):
        app = self.running() or max(
            (p.parent for p in ADDON_DATA.glob(f"{PREFIX}*/app.log")),
            key=lambda p: (p / "app.log").stat().st_mtime).name[len(PREFIX):]
        regex = re.compile(pattern, re.IGNORECASE) if pattern else NOTABLE
        entries = self.log_of(app).entries
        show([f"{t:.2f} {clean(' '.join(text.split()))}" for t, text in entries if regex.search(text)], int(lines))

    def do_kodilog(self, pattern=None, lines="40"):
        with open(KODI_LOG, "rb") as f:
            # A Kodi restart starts a new log.
            f.seek(self.kodi_offset if self.kodi_offset <= os.fstat(f.fileno()).st_size else 0)
            text = f.read().decode("utf-8", "replace").splitlines()
        if pattern:
            regex = re.compile(pattern, re.IGNORECASE)
            text = [x for x in text if regex.search(x)]
        else:
            text = [x for x in text if KODI_PROBLEM.search(x)]
        show([clean(re.sub(r"^\S+ (\S+) T:\d+\s+", r"\1 ", x)) for x in text], int(lines))

    def do_run(self, file, *args):
        code = compile(Path(file).read_text(), Path(file).name, "exec")
        exec(code, {"__name__": "__main__", "box": self, "args": args, "json": json, "re": re, "time": time})

    def do_done(self, *args):
        if LEASE.exists() and read(LEASE) != self.owner and "--force" not in args:
            age = time.time() - LEASE.stat().st_mtime
            if age < CLAIM_SECONDS:
                raise BoxError(f"another session drove this box {age:.0f} s ago; --force cleans up anyway")
        changed = self.mounts()
        self.finish()
        print("  the box is back as it was" if changed else "  nothing to put back")

    # ---- closing

    def close(self):
        """Close the running app & wait for its add-on to end."""
        app = self.running()
        self.stop_playback()
        if not app_running():
            return
        t = time.monotonic()
        close_app()
        if app:
            log = self.log_of(app)
            self.until(lambda: log.poll() or log.last("addon: done", t)[0], 10, "the add-on didn't end")

    def finish(self):
        """Close this tool's app, undo its mounts & delete its files."""
        if self.ours(self.running()):
            self.close()
        for path in self.mounts():
            unmount(path)
            if path.name == "env.json":
                app = path.parent.name[len(PREFIX):]
                base = json.loads(read(ROOT / f"{app}.base.json") or '{"existed": true}')
                if not base["existed"]:
                    path.unlink(missing_ok=True)
        if self.mounts():
            raise BoxError(f"still mounted: {', '.join(str(p) for p in self.mounts())}")
        for path in (BUILDS, SHOTS):
            shutil.rmtree(path, ignore_errors=True)
        for path in (LEASE, STATE, *ROOT.glob("*.json")):
            path.unlink(missing_ok=True)

    # ---- the watcher

    def watch(self):
        """Leave a process on the box that cleans up once no step has run for a while."""
        # Run a copy: the next command replaces the files beside this one.
        code = ROOT / "watch"
        ROOT.mkdir(parents=True, exist_ok=True)
        try:
            with open(ROOT / "watch.lock", "w") as f:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        shutil.copytree(Path(__file__).resolve().parent, code, dirs_exist_ok=True)
        subprocess.Popen([sys.executable, code / "drive.py", "watch"], start_new_session=True, cwd="/",
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def watcher(interval=15):
    with open(ROOT / "watch.lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        while True:
            time.sleep(interval)
            try:
                if not LEASE.exists() and not Box.mounts():
                    return
                if LEASE.exists() and time.time() - LEASE.stat().st_mtime < LEASE_SECONDS:
                    continue
                with open(ROOT / "lock", "w") as step:
                    fcntl.flock(step, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    box = Box()
                    # Someone may be watching what the test left playing.
                    if not box.players() and not box.benchmarking():
                        box.finish()
            except (RuntimeError, OSError, ValueError):
                pass  # A step may be running, or Kodi restarting; try again.


def show(lines, limit):
    if len(lines) > limit:
        print(f"  … {len(lines) - limit} earlier lines")
    for line in lines[-limit:]:
        print(f"  {line}")
    if not lines:
        print("  nothing matched")


def mount(source, target):
    if not source.exists():
        raise BoxError(f"{source} is missing")
    subprocess.run(["mount", "--bind", source, target], check=True)


def unmount(path):
    for _ in range(20):
        if subprocess.run(["umount", path], stderr=subprocess.DEVNULL).returncode == 0:
            return
        time.sleep(0.25)
    raise BoxError(f"cannot unmount {path}; something still uses it")


def end_with_connection():
    """Interrupt this process when the ssh connection that started it closes."""
    parent = os.getppid()

    def check():
        while os.getppid() == parent:
            time.sleep(0.5)
        os.kill(os.getpid(), signal.SIGTERM)
    threading.Thread(target=check, daemon=True).start()


def interrupt(*_):
    raise KeyboardInterrupt


def main():
    if sys.argv[1:] == ["watch"]:
        watcher()
        return
    steps = split_steps(sys.argv[1:])
    if not steps or steps[0][0] in ("help", "-h", "--help"):
        sys.exit(__doc__)
    for step in steps:
        if not hasattr(Box, f"do_{step[0]}"):
            sys.exit(f"box: unknown step {step[0]}; box.sh help lists them")
    signal.signal(signal.SIGTERM, interrupt)
    end_with_connection()
    ROOT.mkdir(parents=True, exist_ok=True)
    box = None
    try:
        with open(ROOT / "lock", "w") as lock:
            try:
                if any(step[0] not in READS for step in steps):
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise BoxError("another box.sh command is running on this box") from None
            box = Box(os.environ.get("PROFILE", ""), os.environ.get("OWNER", ""))
            for step in steps:
                name, args = step[0], step[1:]
                drives = name not in (*READS, "claim", "start", "done")
                if drives:
                    if not LEASE.exists():
                        raise BoxError("start an app first")
                    if read(LEASE) != box.owner:
                        raise BoxError("another session is driving this box; start --force takes over")
                    box.touch()
                if len(steps) > 1:
                    print(" ".join(step))
                if drives and name != "wait":
                    box.mark = time.monotonic()
                try:
                    getattr(box, f"do_{name}")(*args)
                finally:
                    if drives:
                        box.report()
                    if drives or name == "start":
                        box.save()
    except (RuntimeError, OSError, ValueError, TypeError, subprocess.CalledProcessError) as e:
        sys.exit(f"box: {e}")
    except KeyboardInterrupt:
        # Don't leave a test playing on the TV.
        if box and box.ours(box.running()):
            box.stop_playback()
        sys.exit(130)


if __name__ == "__main__":
    main()
