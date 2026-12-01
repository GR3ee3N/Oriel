"""Kodi's player callbacks, the player state the app reads, and the output
mode Kodi switches to for a file."""
import xbmc


def output_mode():
    try:
        with open("/sys/class/display/mode") as f:
            return f.read().strip()
    except OSError:
        return None


def player_state(state="idle", time=0, duration=None, session=None, meta=None, ended=None):
    """Build player state with every field present, using null for unknown or
    absent values. Track lists remain null until this session's file starts.
    """
    return {"state": state, "time": time, "duration": duration, "session": session, "meta": meta,
            "ended": ended, "audio": None, "subtitles": None, "audioIndex": None, "subtitleIndex": None}


class Player(xbmc.Player):
    def __init__(self, events):
        super().__init__()
        self.events = events

    def onAVStarted(self):
        self.events.put(("started",))

    def onPlayBackStopped(self):
        self.events.put(("ended", "stopped"))

    def onPlayBackEnded(self):
        self.events.put(("ended", "ended"))

    def onPlayBackError(self):
        self.events.put(("ended", "error"))
