"""Run an Oriel app inside Kodi: the Flutter app draws through
vfs.oriel.display and Kodi plays the media.

The app reads this add-on's state and remote keys from a Unix socket and
sends its commands there (link.py). Kodi callbacks, the display add-on and
the app's commands queue events; one controller thread owns the state and
makes Kodi calls, so callbacks never block on it.

Phases: starting until the app draws its first frame, then browse; loading,
playing and osd while Kodi plays. In loading and playing the app is hidden
over the video; osd shows it over the video with its controls.

Commands: ready, exit, media-source, play, hidden, set-paused, stop, seek-to,
audio, subtitle, osd-on, osd-off, fonts-install, fonts-remove and debug-log.
Setting an already active state succeeds without further action. Relative
media paths go through the media proxy with the source's headers; absolute
URLs play directly.

Positions use the item's timeline. streamOffset is where a stream that
begins partway through an item starts. During playback Kodi handles actions
the display add-on marks with the kodi flag; other named keys open the
controls, and unnamed actions such as volume leave the app hidden.

Close the playback window before stopping playback. Closing it during
Kodi's stop operation deadlocks the GUI.

An optional env.json in the add-on's data folder adds variables to the
embedder's environment, such as {"ORIEL_STATS": "5"}.
"""
import inspect
import json
import os
import queue
import threading
import time
import traceback
import uuid
from urllib.parse import urlsplit

import xbmc
import xbmcaddon
import xbmcgui
import xbmcvfs

import display
from embedder import DISPLAY_GONE, Embedder
from fonts import Fonts
from log import close_log, debug, dev, log, open_log, set_debug, set_dev, write_raw
from player import Player, output_mode, player_state
from proxy import ProxyProcess
from link import Link

# The app's link to the add-on.
SOCKET = "/run/oriel-app/app.sock"

# Remote keys by name, with the Kodi actions that send them. Kodi routes
# colour buttons to other windows and maps channel keys to page up/down.
KEYS = {
    "left": (1,),
    "right": (2,),
    "up": (3,),
    "down": (4,),
    "select": (7,),
    "back": (10, 92),  # Previous menu and Back.
    "info": (11,),
    "menu": (117,),  # Context menu.
    "playpause": (12, 79, 229),  # Pause, Play and Play/Pause.
    "stop": (13,),
    "next": (14,),
    "previous": (15,),
    "fastforward": (77,),
    "rewind": (78,),
    "pageup": (5,),
    "pagedown": (6,),
    # Remote digits use Number0/1 (58/59) and JumpSMS2-9 (142-149).
    # Keyboard digits use Number0-9 (58-67).
    "0": (58,),
    "1": (59,),
    **{str(n): (58 + n, 140 + n) for n in range(2, 10)},
}
KEY_NAMES = {action: name for name, actions in KEYS.items() for action in actions}
# Kodi executes built-in keymap commands such as RunAddon without app input.
ACTION_BUILT_IN_FUNCTION = 122

KODI_VIDEO_WINDOWS = (12005, 12901)

# Volume, notification, seek and busy dialogs leave input with the app.
# Other dialogs take input and require the app to be hidden.
PASSIVE_DIALOGS = (9999, 10104, 10107, 10115, 10138, 10151, 10160)

# Embedder restarts allowed within RESTART_WINDOW seconds before the app closes.
RESTARTS = 2
RESTART_WINDOW = 300

# Fallback before hiding the overlay if the app never confirms its cleared frame.
HIDE_FALLBACK = 0.5
# Monotonic debounce/poll windows in seconds.
AWAY_DELAY = 1.0
IDLE_DELAY = 0.75
TRACK_POLL = 1.0
SUBTITLE_ASKED_TTL = 5.0

TRACK_PROPERTIES = ["audiostreams", "subtitles", "currentaudiostream", "currentsubtitle", "subtitleenabled"]
# Preserve the requested subtitle selection across audio switches in select_tracks.
KEEP = "keep"

# Treat Back immediately after the controls close as their input, not a playback stop.
BACK_GRACE = 1.0
# Kodi setting value for restoring the browse display mode after playback:
# "Adjust display refresh rate: On start / stop".
REFRESH_ON_START_STOP = 2
# Maximum wait in seconds for the browse display mode to return.
MODE_WAIT = 5.0
# Seconds after playback starts to watch for the output switching to the
# file's mode.
SWITCH_WAIT = 2.0
# Seconds after a switch of the output mode before the paused playback seeks,
# by which Kodi has reopened the audio output and the TV has locked to the mode.
RESYNC_SETTLE = 1.5
# Seconds between that seek and resuming playback.
RESYNC_RESUME = 0.25


def now():
    return time.monotonic()


def data_dir():
    path = xbmcvfs.translatePath(f"special://profile/addon_data/{xbmcaddon.Addon().getAddonInfo('id')}")
    os.makedirs(path, exist_ok=True)
    return path


def read_env(path):
    try:
        with open(path) as f:
            env = json.load(f)
    except FileNotFoundError:
        return {}
    if not isinstance(env, dict) or not all(isinstance(v, str) for v in env.values()):
        raise RuntimeError(f"{path}: expected an object of strings")
    return env


def command(name, log=False):
    """Register a command handler with fields as keyword arguments and a
    JSON-serializable return value as the result. log=True includes fields
    in logs; keep it disabled for commands carrying secrets.
    """

    def register(method):
        method.oriel_command = (name, log)
        return method

    return register


class CommandError(Exception):
    """Refuse a command with a message and an invalid or unavailable code.

    The app gets the refusal; the log gets it without a traceback.
    """

    def __init__(self, message, code="unavailable"):
        if code not in ("invalid", "unavailable"):
            raise ValueError(f"not a refusal: {code}")
        super().__init__(message)
        self.code = code


# Validate command values before changing state; None selects optional defaults.

def invalid(name, what):
    return CommandError(f"{name} must be {what}", "invalid")


def number(name, value, optional=False):
    if value is None and optional:
        return None
    if isinstance(value, bool) or not isinstance(value, (int, float)) or value < 0:
        raise invalid(name, "a number, 0 or more")
    return float(value)


# Bound track indexes to Kodi's signed C int range.
INDEX_MAX = 2**31 - 1


def integer(name, value, minimum, optional=False):
    if value is None and optional:
        return None
    if isinstance(value, bool) or not isinstance(value, int) or not minimum <= value <= INDEX_MAX:
        raise invalid(name, f"a whole number from {minimum} to {INDEX_MAX}")
    return value


def text(name, value, optional=False):
    if value is None and optional:
        return None
    if not isinstance(value, str):
        raise invalid(name, "a string")
    return value


def failure(code, message):
    """A command's refusal (invalid, unavailable) or failure (failed)."""
    return {"error": message, "code": code}


class Monitor(xbmc.Monitor):
    def __init__(self, events):
        super().__init__()
        self.events = events

    def onNotification(self, sender, method, data):
        # Accept Other.System.OnSleep as a manually sent sleep event for tests.
        if method in ("System.OnSleep", "Other.System.OnSleep"):
            self.events.put(("sleep",))


class App:
    def __init__(self):
        addon = xbmcaddon.Addon()
        name = addon.getAddonInfo("name")
        path = addon.getAddonInfo("path")
        self.data_dir = data_dir()
        # Identifies this app run; a restarted embedder keeps it.
        self.run_id = uuid.uuid4().hex
        self.env = read_env(os.path.join(self.data_dir, "env.json"))
        self.dev_log = self.env.get("ORIEL_DEV_LOG") == "1"
        self.debug_forced = self.dev_log or self.env.get("ORIEL_DEBUG_LOG") == "1"
        set_debug(self.debug_forced)
        set_dev(self.dev_log)
        self.events = queue.Queue()
        self.tick_pending = threading.Event()
        self.exiting = False
        self.phase = "starting"
        self.away_since = None
        self.covered = False
        self.main_window_id = None
        # Retain the Kodi window to restore when the app closes.
        self.start_window_id = xbmcgui.getCurrentWindowId()
        # Kodi's screensaver would show Kodi's menu, so the app shows its own
        # after Kodi's idle delay; None when Kodi's screensaver is off.
        self.screensaver = screensaver_minutes()
        self.inhibited = None
        self.restarts = []
        self.commands = {}
        for attr, value in vars(type(self)).items():
            if hasattr(value, "oriel_command"):
                command_name, logged = value.oriel_command
                self.commands[command_name] = (getattr(self, attr), logged)
        mark = os.path.join(path, "resources", "mark.png")
        self.mark = mark if os.path.isfile(mark) else None

        self.player_state = player_state()
        self.start_streams = {}
        # Retain the last requested (subtitle index, visibility) until Kodi reports it.
        self.subtitle_asked = None
        self.subtitle_asked_at = 0.0
        # Kodi starts each stream at time 0; add streamOffset for the item timeline.
        # Prefer the app's duration for transcodes; None falls back to Kodi's duration.
        self.stream_offset = 0.0
        self.duration = None
        self.proxy = ProxyProcess(log, dev_log=self.dev_log)
        self.hide_timer = None
        self.media_source = False
        self.loading_since = 0.0
        self.replaced_at = -1e9
        self.replacing = False
        self.played_url = None
        # Track whether the display add-on's playback window is open.
        self.osd_open = False
        self.osd_off_at = 0.0
        self.player = Player(self.events)
        self.idle_since = None
        self.tracks_at = 0.0
        # Retain the browse output mode and the deadline for showing the app again.
        self.browse_mode = None
        self.show_by = None
        # Output mode last seen during startup, when the held playback seeks and
        # resumes, and when to stop waiting for a switch; see resync.
        self.resync_output = None
        self.resync_at = None
        self.resume_at = None
        self.resync_until = None

        self.fonts = Fonts(os.path.join(path, "resources", "fonts.json"), self.data_dir,
                           lambda: self.events.put(("fonts",)),
                           lambda message: xbmc.log(f"{name}: {message}", xbmc.LOGINFO))

        self.display = display.connect(self.events)
        if not self.display:
            raise display.Unavailable()
        # Release the single display connection if startup fails.
        try:
            self.link = Link(SOCKET, self.queue_command)
            self.embedder = Embedder(
                write_raw, lambda code: self.events.put(("embedder-exit", code)), log)
        except Exception:
            self.display.stop()
            raise

    # State and the controller loop.

    def mode(self):
        """Return browse, osd (the app over video) or video (the app hidden)."""
        return {"osd": "osd", "loading": "video", "playing": "video"}.get(self.phase, "browse")

    def app_shown(self):
        return self.mode() != "video"

    def state(self):
        return {
            "run": self.run_id,
            "screensaver": self.screensaver,
            "mode": self.mode(),
            "player": dict(self.player_state),
            "fonts": self.fonts.state(),
        }

    def publish(self):
        self.link.publish(self.state())

    def start(self):
        self.link.start()
        self.publish()
        self.start_embedder()
        threading.Thread(target=self.tick, name="oriel-tick", daemon=True).start()

    def start_embedder(self):
        self.embedder.start(SOCKET, self.data_dir, self.env)

    def tick(self):
        monitor = Monitor(self.events)
        # This thread keeps the Kodi script interpreter alive.
        while not self.exiting and not monitor.waitForAbort(0.25):
            if not self.tick_pending.is_set():
                self.tick_pending.set()
                self.events.put(("tick",))
        self.events.put(("abort",))

    def run(self):
        try:
            self.loop()
        finally:
            # Close the display connection even if app cleanup fails.
            if not self.exiting:
                log("controller died")
                self.close()

    def loop(self):
        while True:
            kind, *args = self.events.get()
            try:
                self.handle(kind, args)
            except Exception:
                log("error handling", kind)
                log(traceback.format_exc())
            if self.exiting:
                return

    def handle(self, kind, args):
        # Download progress and window/overlay transitions are dev-trace noise.
        if kind in ("fonts", "display-window", "hide"):
            dev("event", kind, *args)
        elif kind not in ("key", "tick", "command"):
            log("event", kind, *args)
        if kind == "key":
            self.on_action(*args)
        elif kind == "command":
            self.on_command(*args)
        elif kind == "tick":
            self.tick_pending.clear()
            self.on_tick()
        elif kind == "hide":
            self.hide_timer = None
            if not self.app_shown():
                self.display.draw(False)
        elif kind == "started":
            self.on_started()
        elif kind == "ended":
            self.on_ended(*args)
        elif kind == "fonts":
            self.publish()
        elif kind == "embedder-exit":
            self.on_embedder_exit(*args)
        elif kind == "sleep":
            self.close()
        elif kind == "display-window":
            self.on_display_window(*args)
        elif kind == "display-gone":
            log("vfs.oriel.display went away")
            self.close()
        elif kind == "abort":
            self.close()
        else:
            log("ignored event", kind)

    def queue_command(self, command, reply):
        """Queue a command from the link for the controller, which answers through reply."""
        self.events.put(("command", command, reply))

    def on_command(self, command, reply):
        fields = dict(command)
        name = fields.pop("cmd")
        if name not in self.commands:
            log("command", name, "unknown")
            return reply(failure("invalid", f"unknown command {name}"))
        handler, logged = self.commands[name]
        emit = dev if name in ("hidden", "osd-on", "osd-off") else log
        emit("command", name, *([fields] if logged else []))
        try:
            inspect.signature(handler).bind(**fields)
        except TypeError as e:
            log("command", name, "refused:", e)
            return reply(failure("invalid", str(e)))
        try:
            result = handler(**fields)
        except CommandError as e:
            log("command", name, "refused:", e)
            return reply(failure(e.code, str(e)))
        except Exception as e:
            log("command", name, "failed")
            log(traceback.format_exc())
            return reply(failure("failed", str(e) or type(e).__name__))
        reply({"result": result})

    def require(self, *phases):
        if self.phase not in phases:
            raise CommandError(f"not possible in {self.phase}")

    # The app's windows, keys and visibility.

    def on_display_window(self, name, window_id, state):
        if name == "browse" and state == "opened" and self.main_window_id is None:
            self.main_window_id = window_id

    def _cancel_hide(self):
        if self.hide_timer is not None:
            self.hide_timer.cancel()
            self.hide_timer = None

    def show_app(self):
        self._cancel_hide()
        if self.show_by is None and not self.covered:
            self.display.draw(True)

    def hide_later(self):
        self._cancel_hide()
        timer = threading.Timer(HIDE_FALLBACK, self.events.put, (("hide",),))
        timer.daemon = True
        self.hide_timer = timer
        timer.start()

    def on_action(self, action_id, sent, kodi):
        key = KEY_NAMES.get(action_id)
        dev(f"key received in {self.phase}, queued {(now() - sent) * 1e3:.1f} ms")
        if action_id == ACTION_BUILT_IN_FUNCTION or self.intercept_key(key, sent, kodi):
            return
        if key is not None and self.phase != "starting" and self.app_shown():
            self.link.send({"key": key})

    def intercept_key(self, key, sent, kodi):
        """Handle a key during playback instead of passing it to the app.

        Unnamed keys use None; kodi indicates that Kodi also handles the action.
        """
        if key is None:
            return False
        if self.phase in ("playing", "osd") and kodi:
            # Kodi handles these actions; its stop completes through on_ended.
            if key != "stop" and self.phase == "playing":
                self.show_osd()
        elif self.phase in ("loading", "playing") and key == "back" or self.phase == "loading" and key == "stop":
            if self.phase == "loading" or sent - self.osd_off_at > BACK_GRACE:
                self.stop_playback(f"{key} during playback")
        elif self.phase == "playing":
            self.show_osd()
        else:
            return False
        return True

    def inhibit(self, on):
        if on != self.inhibited:
            self.inhibited = on
            xbmc.executebuiltin(f"InhibitScreensaver({'true' if on else 'false'})")

    def on_tick(self):
        self.inhibit(self.phase == "browse" and self.screensaver is not None)
        self.check_covered()
        self.poll()
        if self.phase == "browse":
            self.check_away()

    def check_away(self):
        """Treat navigation away from the app's Kodi window as an exit."""
        # Use the browse window id reported by vfs.oriel.display.
        if self.covered or self.main_window_id is None:
            self.away_since = None
            return
        current = xbmcgui.getCurrentWindowId()
        if current in KODI_VIDEO_WINDOWS or xbmc.getCondVisibility("Player.HasMedia"):
            # Allow Kodi time to leave fullscreen video after playback stops.
            self.away_since = None
        elif current != self.main_window_id:
            t = now()
            if self.away_since is None:
                self.away_since = t
            elif t - self.away_since >= AWAY_DELAY:
                log("Kodi left our window for", current)
                self.close()
        else:
            self.away_since = None

    def check_covered(self):
        """Hide the app while a blocking Kodi dialog or screensaver is visible."""
        if self.phase == "starting":
            return
        dialog = xbmcgui.getCurrentWindowDialogId()
        ours = self.osd_open and dialog == self.display.ids.get("player")
        covered = xbmc.getCondVisibility("System.ScreenSaverActive") or (dialog not in PASSIVE_DIALOGS and not ours)
        if covered == self.covered:
            return
        self.covered = covered
        debug("covered by Kodi" if covered else "uncovered", "dialog", dialog)
        if covered:
            self.display.draw(False)
        elif self.app_shown():
            self.show_app()

    def on_embedder_exit(self, code):
        t = now()
        self.restarts = [r for r in self.restarts if t - r < RESTART_WINDOW]
        if code == DISPLAY_GONE:
            log("vfs.oriel.display went away - closing")
            return self.close()
        if code == 0 or len(self.restarts) >= RESTARTS:
            log("embedder ended with", code, "- closing")
            return self.close()
        self.restarts.append(t)
        log("embedder died with", code, "- starting it again")
        self.start_embedder()

    def close(self):
        if self.exiting:
            return
        self._cancel_hide()
        self.close_osd()
        # Stop the app's playback before shutting down its media source.
        try:
            if self.player.isPlaying() and self.is_ours(self.player.getPlayingFile()):
                log("stopping the playback with the app")
                self.player.stop()
        except RuntimeError:
            pass
        except Exception:
            # Complete shutdown even if the ownership check raises.
            log("is_ours failed")
            log(traceback.format_exc())
        self.exiting = True
        log("closing")
        self.fonts.stop()
        self.embedder.stop()
        self.display.stop()
        # Restore a Kodi window with active content before the app window closes.
        current = xbmcgui.getCurrentWindowId()
        if current == self.main_window_id or current in KODI_VIDEO_WINDOWS:
            xbmc.executebuiltin(f"ActivateWindow({self.start_window_id})")
        self.inhibit(False)
        self.proxy.stop()

    @command("ready")
    def cmd_ready(self):
        self.display.started()
        if self.phase == "starting":
            self.phase = "browse"

    @command("exit")
    def cmd_exit(self):
        # Reply before closing so the caller receives the result before SIGTERM.
        self.events.put(("abort",))

    @command("debug-log", log=True)
    def cmd_debug_log(self, on):
        if not isinstance(on, bool):
            raise CommandError("on must be true or false", "invalid")
        set_debug(self.debug_forced or on)

    # Fonts.

    @command("fonts-install")
    def cmd_fonts_install(self):
        if not self.fonts.install():
            raise CommandError("the fonts are downloading or this build has none")
        self.publish()

    @command("fonts-remove")
    def cmd_fonts_remove(self):
        if not self.fonts.remove():
            raise CommandError("the fonts are downloading")
        self.publish()

    # Playback.

    def media_url(self, path):
        """Resolve the app's media and subtitle paths to Kodi playback URLs."""
        if urlsplit(path).scheme:
            return path
        if not self.media_source or not self.proxy.url:
            raise CommandError("no media source")
        return self.proxy.url + path

    def is_ours(self, file):
        """Return True for the app's playback, which stops when the app closes."""
        return file == self.played_url or (self.proxy.url is not None and file.startswith(self.proxy.url + "/"))

    def end(self):
        """Return the stream end on the item timeline, or None while unknown."""
        if self.duration:
            return self.duration
        total = self.player.getTotalTime()
        return self.stream_offset + total if total > 0 else None

    def set_player(self, **changes):
        changed = {k for k, v in changes.items() if self.player_state[k] != v}
        if not changed:
            return
        self.player_state.update(changes)
        # The position moves every second; the app gets it alone.
        if changed == {"time"}:
            self.link.publish_time(self.player_state["time"])
        else:
            self.publish()

    @command("media-source")
    def cmd_media_source(self, base, headers=None):
        base = text("base", base)
        if headers is not None and (
            not isinstance(headers, dict) or not all(isinstance(k, str) and isinstance(v, str) for k, v in headers.items())
        ):
            raise invalid("headers", "an object of strings")
        # Keep source headers out of logs because they can contain tokens.
        log("media source", base)
        try:
            self.proxy.set_source(base, headers or {})
        except ValueError as e:
            raise CommandError(str(e), "invalid") from e
        except RuntimeError as e:
            raise CommandError(str(e)) from e
        self.media_source = True

    @command("play")
    def cmd_play(self, path, title=None, session=None, position=None, streamOffset=None, duration=None,
                 audio=None, subtitle=None, subtitleFile=None, meta=None):
        self.require("browse", "loading", "playing", "osd")
        url = self.media_url(text("path", path))
        title = text("title", title, optional=True) or ""
        text("session", session, optional=True)
        position = number("position", position, optional=True) or 0.0
        stream_offset = number("streamOffset", streamOffset, optional=True) or 0.0
        duration = number("duration", duration, optional=True) or None
        integer("audio", audio, 0, optional=True)
        integer("subtitle", subtitle, -1, optional=True)
        if text("subtitleFile", subtitleFile, optional=True):
            self.media_url(subtitleFile)
        if meta is not None and not isinstance(meta, dict):
            raise invalid("meta", "an object")
        start = position - stream_offset
        if start < 0:
            raise CommandError("the position is before the stream's beginning", "invalid")
        # Preserve pause state for same-session replacements, including files still loading.
        same = session is not None and session == self.player_state["session"]
        paused = same and (self.player_state["state"] == "paused"
                           or self.phase == "loading" and self.start_streams.get("paused"))
        # Kodi replaces files without stopping, such as on a transcode seek;
        # ignore end notifications for the previous file.
        if self.phase != "browse":
            self.close_osd()
            self.replaced_at = now()
            self.replacing = True
        else:
            self.replacing = False
            if self.show_by is None:
                self.browse_mode = output_mode()
        self.show_by = None
        self.phase = "loading"
        self.loading_since = now()
        self.stream_offset = stream_offset
        self.duration = duration
        self.subtitle_asked = None
        self.resync_output = output_mode()
        self.resync_at = self.resume_at = self.resync_until = None
        # Defer track selection until on_started; subtitle -1 disables subtitles.
        self.start_streams = {
            "audio": audio, "subtitle": subtitle, "subtitleFile": subtitleFile, "paused": paused,
        }
        log("playback requested: position", position, "stream offset", stream_offset,
            "audio", audio, "subtitle", subtitle, "subtitle file", bool(subtitleFile),
            "paused", bool(paused), "output", output_mode())
        # Retain metadata so a restarted app can pick up the playback.
        self.player_state = player_state("loading", int(position), duration and int(duration), session, meta)
        self.publish()
        self.hide_later()
        item = xbmcgui.ListItem(title)
        if start:
            item.setProperty("StartOffset", f"{start:.3f}")
        self.played_url = url
        self.player.play(url, item)

    @command("hidden")
    def cmd_hidden(self):
        self._cancel_hide()
        if not self.app_shown():
            self.display.draw(False)

    @command("osd-off")
    def cmd_osd_off(self):
        if self.phase == "playing":
            return
        self.require("osd")
        self.phase = "playing"
        self.osd_off_at = now()
        self.publish()
        self.hide_later()

    @command("set-paused", log=True)
    def cmd_set_paused(self, paused):
        self.require("playing", "osd")
        if not isinstance(paused, bool):
            raise CommandError("paused must be true or false", "invalid")
        # The viewer's choice ends a startup hold.
        self.resync_at = self.resume_at = self.resync_until = None
        # Set an explicit pause state because Kodi may already have handled Play/Pause.
        if jsonrpc("Player.PlayPause", playerid=1, play=not paused) is None:
            raise CommandError("Kodi refused")

    @command("stop")
    def cmd_stop(self):
        if self.phase in ("loading", "playing", "osd"):
            self.stop_playback("stop from the app")

    @command("seek-to", log=True)
    def cmd_seek_to(self, seconds):
        self.require("playing", "osd")
        seconds = number("seconds", seconds)
        end = self.end()
        if seconds < self.stream_offset or (end is not None and seconds > end):
            raise CommandError("outside the stream")
        # An explicit seek ends any startup resync hold so resync won't seek back.
        if self.resync_at is not None:
            self.resume()
        else:
            self.resync_until = None
        self.player.seekTime(seconds - self.stream_offset)

    @command("audio", log=True)
    def cmd_audio(self, index):
        self.require("playing", "osd")
        self.select_tracks(audio=integer("index", index, 0), subtitle=KEEP)

    @command("subtitle")
    def cmd_subtitle(self, index=None, file=None):
        self.require("playing", "osd")
        index = integer("index", index, -1, optional=True)
        if text("file", file, optional=True):
            self.media_url(file)
        log("subtitle: index", index, "file", bool(file))
        self.select_tracks(subtitle=-1 if index is None else index, file=file)

    @command("osd-on")
    def cmd_osd_on(self):
        # Playback prompts can ask for the app to show.
        if self.phase == "osd":
            return
        self.require("playing")
        self.show_osd()

    def stop_playback(self, why):
        # Close the playback window before stopping to prevent the Kodi GUI deadlock described above.
        self.on_ended(why)
        xbmc.executebuiltin("PlayerControl(Stop)")

    def show_osd(self):
        self.phase = "osd"
        self.publish()
        self.show_app()

    def select_tracks(self, audio=None, subtitle=None, file=None):
        """Apply track changes only when needed: Kodi reopens and seeks the stream
        on audio or embedded-subtitle selection, which can disturb A/V sync.
        Subtitle -1 disables subtitles, None leaves Kodi's selection, and KEEP
        preserves the viewer's choice; a subtitle file overrides these options.
        """
        # Kodi queues switches and reports them after applying them. Base decisions
        # on active tracks, using the last requested subtitle while its report is pending.
        tracks = jsonrpc("Player.GetProperties", playerid=1, properties=[
            "currentaudiostream", "currentsubtitle", "subtitleenabled", "subtitles"]) or {}
        debug("tracks: active audio", (tracks.get("currentaudiostream") or {}).get("index"),
              "subtitle", (tracks.get("currentsubtitle") or {}).get("index"),
              "visible", tracks.get("subtitleenabled"), "pending subtitle", self.subtitle_asked,
              "requested audio", audio, "subtitle", subtitle, "file", bool(file))
        index, shown = self.subtitle_asked or (
            (tracks.get("currentsubtitle") or {}).get("index"), tracks.get("subtitleenabled"))
        showing = index if shown else None
        replaced = False
        if audio is not None and (tracks.get("currentaudiostream") or {}).get("index") != audio:
            log("switching audio to", audio)
            self.player.setAudioStream(audio)
            # Audio changes replace or hide forced subtitles according to audio language,
            # even when the current forced subtitle is hidden.
            replaced = any(s["index"] == index and s.get("isforced") for s in tracks.get("subtitles", []))
        if subtitle == KEEP:
            subtitle = (-1 if showing is None else showing) if replaced else None
        if file:
            log("loading subtitle file")
            self.player.setSubtitles(self.media_url(file))
            self.subtitle_asked = None
        elif subtitle is None:
            pass
        elif subtitle < 0:
            self.player.showSubtitles(False)
            self.subtitle_asked = (index, False)
            self.subtitle_asked_at = now()
        else:
            # Showing a hidden subtitle does not restore its demuxed packets;
            # reselect it unless it is already visible.
            if replaced or showing != subtitle:
                log("switching subtitle to", subtitle, "after audio replacement", replaced)
                self.player.setSubtitleStream(subtitle)
            self.player.showSubtitles(True)
            self.subtitle_asked = (subtitle, True)
            self.subtitle_asked_at = now()

    def on_started(self):
        if self.phase != "loading":
            return
        self.replacing = False
        log("playback A/V started after", f"{now() - self.loading_since:.3f}", "s, output", output_mode())
        streams = self.start_streams or {}
        self.select_tracks(streams.get("audio"), streams.get("subtitle"), streams.get("subtitleFile"))
        self.phase = "playing"
        self.tracks_at = 0.0
        # Watch for a switch of the output mode; see resync. Kodi seeks
        # inaccurately in streams whose duration the app supplies.
        if self.duration is None and not streams.get("paused"):
            self.resync_until = now() + SWITCH_WAIT
        self.publish()
        self.open_osd()
        if streams.get("paused"):
            self.player.pause()
            self.show_osd()

    def on_ended(self, why):
        if why in ("stopped", "ended") and now() - self.replaced_at < 5:
            if self.player.isPlayingVideo() or (self.replacing and self.phase == "loading"):
                self.replacing = False
                log("ignored: the end of the file replaced")
                return
        self.replacing = False
        self.close_osd()
        if self.phase in ("loading", "playing", "osd"):
            log("back to browse:", why)
            # A stop before successful startup can mean Kodi failed to open the file.
            if why in ("error", "did not start") or (why == "stopped" and self.phase == "loading"):
                ended = "error"
            elif why == "ended" or (why == "no longer playing" and self.near_end()):
                ended = "ended"
            else:
                ended = "stopped"
            self.phase = "browse"
            s = self.player_state
            self.player_state = player_state("idle", s["time"], s["duration"], s["session"], s["meta"], ended)
            self.publish()
            # Wait for the browse output mode so the TV's mode switch does not
            # interrupt a briefly visible app.
            if (self.browse_mode and output_mode() != self.browse_mode
                    and kodi_setting("videoplayer.adjustrefreshrate") == REFRESH_ON_START_STOP):
                log("waiting for the output to go back to", self.browse_mode)
                self.show_by = now() + MODE_WAIT
            else:
                self.show_app()

    def near_end(self):
        # Polling can detect playback end before Kodi delivers its callback.
        t, d = self.player_state["time"], self.player_state["duration"]
        return d is not None and t >= d - 10

    def open_osd(self):
        self.osd_open = True
        self.display.open("player")

    def close_osd(self):
        if self.osd_open:
            self.osd_open = False
            self.display.close("player", wait=2)

    def poll(self):
        if self.show_by is not None and (output_mode() == self.browse_mode or now() > self.show_by):
            log("output", output_mode(), "- showing the app")
            self.show_by = None
            self.show_app()
        if self.phase in ("playing", "osd"):
            t = now()
            # Polling also detects playback ends without a Kodi callback.
            if not self.player.isPlayingVideo():
                if self.idle_since is None:
                    self.idle_since = t
                elif t - self.idle_since >= IDLE_DELAY:
                    self.idle_since = None
                    self.on_ended("no longer playing")
                return
            self.idle_since = None
            holding = self.resync_until is not None
            if holding:
                self.resync()
            try:
                end = self.end()
                paused = not holding and xbmc.getCondVisibility("Player.Paused")
                self.set_player(
                    state="paused" if paused else "playing",
                    time=int(self.stream_offset + self.player.getTime()),
                    duration=None if end is None else int(end))
            except RuntimeError:
                pass
            # Refresh tracks once a second because Kodi applies requested changes asynchronously.
            if t - self.tracks_at >= TRACK_POLL:
                self.tracks_at = t
                self.update_tracks()
        elif self.phase == "loading" and now() - self.loading_since > 30:
            # Detect startup failures that Kodi did not report through a callback.
            self.stop_playback("did not start")

    def resync(self):
        """Kodi starts the audio before it switches the output to the file's
        mode, and with passthrough the sound can then stay late. Kodi delays
        the switch while paused, so playback pauses once the output switches,
        stays paused until RESYNC_SETTLE after the last switch, seeks to its
        position and resumes. The state reports playing meanwhile."""
        t = now()
        mode = output_mode()
        if self.resume_at is not None:
            if t >= self.resume_at:
                self.resume()
        elif mode != self.resync_output:
            if self.resync_at is None:
                log("pausing while the output switches to", mode)
                jsonrpc("Player.PlayPause", playerid=1, play=False)
            self.resync_output = mode
            self.resync_at = t + RESYNC_SETTLE
            self.resync_until = max(self.resync_until, self.resync_at)
        elif self.resync_at is not None and t >= self.resync_at:
            try:
                position = self.player.getTime()
            except RuntimeError:
                self.resume()
                return
            log("restarting playback at", f"{position:.3f}", "after the output switched to", mode)
            self.player.seekTime(position)
            self.resume_at = t + RESYNC_RESUME
        elif self.resync_at is None and t > self.resync_until:
            self.resync_until = None

    def resume(self):
        self.resync_at = self.resume_at = self.resync_until = None
        jsonrpc("Player.PlayPause", playerid=1, play=True)

    def update_tracks(self):
        r = jsonrpc("Player.GetProperties", playerid=1, properties=TRACK_PROPERTIES)
        if not r:
            return
        audio = (r.get("currentaudiostream") or {}).get("index")
        sub_index = (r.get("currentsubtitle") or {}).get("index")
        sub_enabled = r.get("subtitleenabled")
        if self.subtitle_asked is not None:
            asked_index, asked_shown = self.subtitle_asked
            matched = (not asked_shown and not sub_enabled) or (asked_shown and sub_enabled and sub_index == asked_index)
            if matched or now() - self.subtitle_asked_at >= SUBTITLE_ASKED_TTL:
                self.subtitle_asked = None
        subtitle = sub_index if sub_enabled else None
        if (audio, subtitle) != (self.player_state["audioIndex"], self.player_state["subtitleIndex"]):
            log("tracks reported: audio", audio, "subtitle", subtitle, "output", output_mode())
        audio_tracks = [{"index": a["index"], "language": a.get("language", ""), "name": a.get("name", ""),
                         "codec": a.get("codec", ""), "channels": a.get("channels", 0)}
                        for a in r.get("audiostreams", [])]
        sub_tracks = [{"index": s["index"], "language": s.get("language", ""), "name": s.get("name", ""),
                       "forced": s.get("isforced", False), "impaired": s.get("isimpaired", False)}
                      for s in r.get("subtitles", [])]
        if (audio_tracks, sub_tracks) != (self.player_state["audio"], self.player_state["subtitles"]):
            debug("tracks available: audio",
                  [(a["index"], a["language"], a["codec"], a["channels"]) for a in audio_tracks],
                  "subtitles",
                  [(s["index"], s["language"], "forced" if s["forced"] else "") for s in sub_tracks])
        self.set_player(audio=audio_tracks, subtitles=sub_tracks, audioIndex=audio, subtitleIndex=subtitle)


def jsonrpc(method, **params):
    """Return the Kodi JSON-RPC result, or None when absent."""
    request = {"jsonrpc": "2.0", "id": 1, "method": method, "params": params}
    try:
        return json.loads(xbmc.executeJSONRPC(json.dumps(request))).get("result")
    except ValueError:
        return None


def kodi_setting(name):
    return (jsonrpc("Settings.GetSettingValue", setting=name) or {}).get("value")


def screensaver_minutes():
    if not kodi_setting("screensaver.mode"):
        return None
    return kodi_setting("screensaver.time") or None


def _os_release_name(path="/etc/os-release"):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if line.startswith("PRETTY_NAME="):
                    return line.split("=", 1)[1].strip().strip('"')
    except OSError:
        pass
    return ""


def _device_model(path="/proc/device-tree/model"):
    try:
        with open(path, "rb") as f:
            return f.read().replace(b"\x00", b"").decode("utf-8", "replace").strip()
    except OSError:
        pass
    return ""


def system_info():
    parts = []
    kodi = xbmc.getInfoLabel("System.BuildVersion").strip()
    if kodi:
        parts.append(f"Kodi {kodi}")
    try:
        disp = xbmcaddon.Addon(display.ADDON).getAddonInfo("version")
        if disp:
            parts.append(f"display {disp}")
    except RuntimeError:
        pass
    os_name = _os_release_name()
    if os_name:
        parts.append(os_name)
    model = _device_model()
    if model:
        parts.append(model)
    return " | ".join(parts)


def run():
    open_log(os.path.join(data_dir(), "app.log"))
    log("start", xbmcaddon.Addon().getAddonInfo("id"), xbmcaddon.Addon().getAddonInfo("version"),
        f"({time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())})",
        "Kodi window", xbmcgui.getCurrentWindowId())
    info = system_info()
    if info:
        log("system:", info)
    app = controller = None
    try:
        app = App()
        app.start()
        controller = threading.Thread(target=app.run, name="oriel-controller", daemon=True)
        controller.start()
        app.display.open("browse", app.mark)
        # Kodi invokes callbacks for objects created here, including the
        # Player, only during Kodi calls made by this thread.
        while controller.is_alive():
            xbmc.sleep(100)
    except display.Unavailable as e:
        log("failed:", e)
        xbmc.executebuiltin(f"Notification({xbmcaddon.Addon().getAddonInfo('name')},{e},8000)")
    except Exception as e:
        log("failed:", repr(e))
        raise
    finally:
        # Run controller cleanup even when Kodi has already closed the app window.
        if controller:
            app.events.put(("abort",))
            controller.join(10)
        elif app:
            app.close()
        if app:
            app.link.stop()
        log("done, Kodi window", xbmcgui.getCurrentWindowId())
        close_log()
