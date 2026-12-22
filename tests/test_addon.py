"""Unit tests for the Kodi add-on Python modules (proxy, link, embedder, display, fonts, app)."""
import http.client
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import shutil
import socket
import sys
import tempfile
import threading
import time
import types
import unittest
from unittest import mock

ADDON = Path(__file__).resolve().parent.parent / "addon"
sys.path.insert(0, str(ADDON))

import embedder  # noqa: E402
import link  # noqa: E402
import log as addon_log  # noqa: E402
import proxy  # noqa: E402


class ProxyTest(unittest.TestCase):
    def test_parse_source_rejects_non_string_base_with_value_error(self):
        for bad in ('{"base": 123}', '{"base": []}', '[]', '{"base": null}'):
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    proxy.parse_source(bad)

    def test_proxy_ephemeral_port_headers_and_502_on_upstream_error(self):
        seen_headers = []

        class UpstreamHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                seen_headers.append(list(self.headers.items()))
                self.send_response(200)
                self.send_header("Content-Length", "2")
                self.end_headers()
                self.wfile.write(b"ok")

            def log_message(self, *args):
                pass

        upstream = HTTPServer(("127.0.0.1", 0), UpstreamHandler)
        upstream_port = upstream.server_address[1]
        threading.Thread(target=upstream.serve_forever, daemon=True).start()
        self.addCleanup(upstream.shutdown)
        self.addCleanup(upstream.server_close)

        logs = []
        proc = proxy.ProxyProcess(lambda *a: logs.append(" ".join(map(str, a))))
        self.addCleanup(proc.stop)
        proc.set_source(
            f"http://127.0.0.1:{upstream_port}",
            {"user-agent": "CustomUA", "X-Token": "abc"},
        )
        self.assertIsNotNone(proc.port)
        self.assertGreater(proc.port, 0)

        # Case-insensitive header merge & Origin header not rejected (no web engine).
        conn = http.client.HTTPConnection("127.0.0.1", proc.port, timeout=5)
        conn.request("GET", "/video", headers={"User-Agent": "Kodi", "Origin": "http://example"})
        res = conn.getresponse()
        body = res.read()
        conn.close()
        self.assertEqual(res.status, 200)
        self.assertEqual(body, b"ok")
        ua_headers = [v for k, v in seen_headers[0] if k.lower() == "user-agent"]
        self.assertEqual(ua_headers, ["CustomUA"])

        # Upstream connection refusal returns 502 instead of abrupt empty EOF.
        dead = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        dead.bind(("127.0.0.1", 0))
        dead_port = dead.getsockname()[1]
        dead.close()
        proc.set_source(f"http://127.0.0.1:{dead_port}", {})
        conn = http.client.HTTPConnection("127.0.0.1", proc.port, timeout=5)
        conn.request("GET", "/video")
        res = conn.getresponse()
        res.read()
        conn.close()
        self.assertEqual(res.status, 502)
        self.assertFalse(any("GET /video -> 200" in line for line in logs))

    def test_dev_log_traces_successful_requests_without_query_strings(self):
        class UpstreamHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Length", "2")
                self.end_headers()
                self.wfile.write(b"ok")

            def log_message(self, *args):
                pass

        upstream = HTTPServer(("127.0.0.1", 0), UpstreamHandler)
        upstream_port = upstream.server_address[1]
        threading.Thread(target=upstream.serve_forever, daemon=True).start()
        self.addCleanup(upstream.shutdown)
        self.addCleanup(upstream.server_close)

        logs = []
        done = threading.Event()

        def capture(*args):
            line = " ".join(map(str, args))
            logs.append(line)
            if "GET /video [bytes=0-1] -> 200" in line:
                done.set()

        proc = proxy.ProxyProcess(capture, dev_log=True)
        self.addCleanup(proc.stop)
        proc.set_source(f"http://127.0.0.1:{upstream_port}", {})
        conn = http.client.HTTPConnection("127.0.0.1", proc.port, timeout=5)
        conn.request("GET", "/video?token=secret123", headers={"Range": "bytes=0-1"})
        res = conn.getresponse()
        res.read()
        conn.close()
        self.assertTrue(done.wait(2), f"expected proxy trace in {logs}")
        self.assertFalse(any("secret123" in line for line in logs))


class EmbedderRedactionTest(unittest.TestCase):
    def test_redacts_media_server_tokens(self):
        samples = [
            ("GET /x?X-Plex-Token=secret123&a=1", "secret123"),
            ("GET /x?X-Plex-Token%3Dsecret123&a=1", "secret123"),
            ('Authorization: MediaBrowser Client="Dormer", Token="jfsecret99"', "jfsecret99"),
            ('Authorization: Emby Client="Lancet", Token="embysecret7"', "embysecret7"),
            ("GET /Items?api_key=jfkey42&Limit=10", "jfkey42"),
            ("Authorization: Bearer eyJhbGciOi.payload.sig", "eyJhbGciOi"),
            ("POST /api/v2/home/users/u1/switch?pin=4829", "4829"),
            ("GET /auth?password=hunter2&pw=secretpw", "hunter2"),
            ("GET /auth?password=hunter2&pw=secretpw", "secretpw"),
            ("GET /api/v1/stream/s/1/seg.m4s?st=tofastreamsecret", "tofastreamsecret"),
        ]
        for line, secret in samples:
            with self.subTest(line=line):
                redacted = embedder.redact(line)
                self.assertNotIn(secret, redacted)


class LogTest(unittest.TestCase):
    def test_rotates_on_startup_and_size_cap_and_redacts(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        path = tmp / "app.log"
        backup = tmp / "app.old.log"

        addon_log.open_log(str(path), max_bytes=120)
        self.addCleanup(addon_log.close_log)
        addon_log.log("first run X-Plex-Token=topsecret")
        addon_log.close_log()
        self.assertNotIn("topsecret", path.read_text(encoding="utf-8"))

        # Re-opening rotates the previous run to app.old.log.
        addon_log.open_log(str(path), max_bytes=120)
        self.assertTrue(backup.exists())
        self.assertIn("first run", backup.read_text(encoding="utf-8"))

        # Exceeding max_bytes rotates mid-run.
        for i in range(6):
            addon_log.write_raw(f"dart: line-{i} {'x' * 30}")
        addon_log.close_log()
        self.assertTrue(backup.exists())
        self.assertLessEqual(path.stat().st_size, 120)

    def test_debug_and_dev_gating(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        path = tmp / "app.log"
        addon_log.open_log(str(path))
        self.addCleanup(addon_log.close_log)
        self.addCleanup(addon_log.set_debug, False)
        self.addCleanup(addon_log.set_dev, False)

        addon_log.set_debug(False)
        addon_log.set_dev(False)
        addon_log.debug("diag-off")
        addon_log.dev("dev-off")

        addon_log.set_debug(True)
        addon_log.debug("diag-on")
        addon_log.dev("dev-still-off")

        addon_log.set_dev(True)
        addon_log.dev("dev-on")
        addon_log.close_log()

        text = path.read_text(encoding="utf-8")
        self.assertNotIn("diag-off", text)
        self.assertNotIn("dev-off", text)
        self.assertIn("diag-on", text)
        self.assertNotIn("dev-still-off", text)
        self.assertIn("dev-on", text)


class LinkTest(unittest.TestCase):
    def test_stop_closes_disconnected_client_socket(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        sock_path = str(tmp / "app.sock")
        srv = link.Link(sock_path, lambda cmd, reply: reply({"result": None}))
        self.addCleanup(srv.stop)
        srv.start()

        # Connect a client, then close the peer so server-side shutdown hits ENOTCONN.
        a, b = socket.socketpair(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(a.close)
        b.close()
        with srv.lock:
            srv.clients[a] = threading.Lock()
        srv.stop()
        self.assertEqual(a.fileno(), -1)

    def test_stop_wakes_accept_thread(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        sock_path = str(tmp / "app.sock")
        srv = link.Link(sock_path, lambda cmd, reply: reply({"result": None}))
        self.addCleanup(srv.stop)
        srv.start()

        # Connect once so accept() has run and returned to blocking in accept().
        client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(client.close)
        client.connect(sock_path)
        self.assertTrue(client.recv(4096))
        client.close()
        time.sleep(0.05)
        self.assertTrue(srv.thread.is_alive())

        srv.stop()
        self.assertFalse(srv.thread.is_alive())


class DisplayTest(unittest.TestCase):
    def test_malformed_key_event_does_not_kill_reader(self):
        xbmc_stub = types.ModuleType("xbmc")
        xbmc_stub.getCondVisibility = lambda _: False
        with mock.patch.dict(sys.modules, {"xbmc": xbmc_stub}):
            import display

            a, b = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
            self.addCleanup(a.close)
            self.addCleanup(b.close)
            events = __import__("queue").Queue()

            def server():
                hello = json.loads(b.recv(4096))
                self.assertEqual(hello, {"hello": display.VERSION})
                b.send(json.dumps({"hello": display.VERSION}).encode())
                # Malformed key event without "t", followed by a valid key event.
                b.send(json.dumps({"key": 7}).encode())
                b.send(json.dumps({"key": 7, "t": 1.25, "kodi": False}).encode())

            t = threading.Thread(target=server, daemon=True)
            t.start()
            d = display.Display(events, a)
            self.addCleanup(d.stop)
            t.join(2)
            event = events.get(timeout=2)
            self.assertEqual(event, ("key", 7, 1.25, False))


class AppLogicTest(unittest.TestCase):
    def _load_app(self):
        xbmc_stub = types.ModuleType("xbmc")
        xbmc_stub.Player = object
        xbmc_stub.Monitor = object
        xbmc_stub.LOGINFO = 1
        xbmc_stub.log = lambda *a, **kw: None
        xbmc_stub.getCondVisibility = lambda _: False
        xbmc_stub.executebuiltin = lambda _: None
        xbmc_stub.executeJSONRPC = lambda _: json.dumps({"result": {}})
        xbmc_stub.sleep = lambda _: None

        xbmcaddon_stub = types.ModuleType("xbmcaddon")
        xbmcgui_stub = types.ModuleType("xbmcgui")
        xbmcgui_stub.getCurrentWindowId = lambda: 10000
        xbmcgui_stub.getCurrentWindowDialogId = lambda: 9999
        xbmcvfs_stub = types.ModuleType("xbmcvfs")
        return {
            "xbmc": xbmc_stub,
            "xbmcaddon": xbmcaddon_stub,
            "xbmcgui": xbmcgui_stub,
            "xbmcvfs": xbmcvfs_stub,
        }

    def _bare_app(self, app_mod):
        a = app_mod.App.__new__(app_mod.App)
        a.run_id = "test-run"
        a.screensaver = None
        a.fonts = mock.Mock()
        a.fonts.state.return_value = None
        a.events = __import__("queue").Queue()
        a.exiting = False
        a.phase = "browse"
        a.covered = False
        a.main_window_id = 13000
        a.player_state = app_mod.player_state()
        a.subtitle_asked = None
        a.subtitle_asked_at = 0.0
        a.replaced_at = -1e9
        a.replacing = False
        a.osd_open = False
        a.browse_mode = None
        a.show_by = None
        a.away_since = None
        a.idle_since = None
        a.tracks_at = 0.0
        a.link = mock.Mock()
        a.display = mock.Mock()
        a.player = mock.Mock()
        a.player.isPlayingVideo.return_value = False
        a.close = mock.Mock()
        a.show_app = mock.Mock()
        a.close_osd = mock.Mock()
        a.debug_forced = False
        return a

    def test_update_tracks_clears_subtitle_asked_when_kodi_matches(self):
        stubs = self._load_app()
        with mock.patch.dict(sys.modules, stubs):
            import app as app_mod

            a = self._bare_app(app_mod)
            a.subtitle_asked = (2, True)
            a.subtitle_asked_at = app_mod.now()
            props = {
                "audiostreams": [],
                "subtitles": [{"index": 2, "language": "eng", "name": "English"}],
                "currentaudiostream": {"index": 0},
                "currentsubtitle": {"index": 2},
                "subtitleenabled": True,
            }
            with mock.patch.object(app_mod, "jsonrpc", return_value=props):
                a.update_tracks()
            self.assertIsNone(a.subtitle_asked)

    def test_on_ended_ignores_replaced_stop_while_new_stream_is_loading(self):
        stubs = self._load_app()
        with mock.patch.dict(sys.modules, stubs):
            import app as app_mod

            a = self._bare_app(app_mod)
            a.phase = "loading"
            a.replaced_at = app_mod.now()
            a.replacing = True
            a.player.isPlayingVideo.return_value = False
            # First stop belongs to the replaced stream while the new stream is still opening.
            a.on_ended("stopped")
            self.assertEqual(a.phase, "loading")
            # A second stop means the new stream itself failed to open.
            a.on_ended("stopped")
            self.assertEqual(a.phase, "browse")
            self.assertEqual(a.player_state["ended"], "error")

    def test_check_away_uses_elapsed_time_not_tick_bursts(self):
        stubs = self._load_app()
        with mock.patch.dict(sys.modules, stubs):
            import app as app_mod

            a = self._bare_app(app_mod)
            t = [100.0]
            with mock.patch.object(app_mod, "now", side_effect=lambda: t[0]):
                for _ in range(5):
                    a.check_away()
                a.close.assert_not_called()
                t[0] = 101.1
                a.check_away()
                a.close.assert_called_once()

    def test_cmd_debug_log_and_play_validate_types(self):
        stubs = self._load_app()
        with mock.patch.dict(sys.modules, stubs):
            import app as app_mod

            a = self._bare_app(app_mod)
            with self.assertRaises(app_mod.CommandError) as ctx:
                a.cmd_debug_log("true")
            self.assertEqual(ctx.exception.code, "invalid")

            a.media_source = True
            a.proxy = mock.Mock()
            a.proxy.url = "http://127.0.0.1:9999"
            with self.assertRaises(app_mod.CommandError) as ctx:
                a.cmd_play("http://example/v.mkv", meta="not-a-dict")
            self.assertEqual(ctx.exception.code, "invalid")

    def test_back_closes_osd_first_and_exits_player_when_osd_is_closed(self):
        stubs = self._load_app()
        with mock.patch.dict(sys.modules, stubs):
            import app as app_mod

            a = self._bare_app(app_mod)
            a.phase = "osd"
            a.osd_off_at = 0.0
            a.hide_timer = None
            a.stop_playback = mock.Mock()
            t = [100.0]
            with mock.patch.object(app_mod, "now", side_effect=lambda: t[0]):
                # Back while OSD is open goes to the app rather than stopping playback.
                a.on_action(92, t[0], False)
                a.link.send.assert_called_once_with({"key": "back"})
                a.stop_playback.assert_not_called()

                # osd-off transitions to playing; display stays drawing until hidden confirms.
                a.cmd_osd_off()
                self.addCleanup(a._cancel_hide)
                self.assertEqual(a.phase, "playing")
                a.display.draw.assert_not_called()

                a.cmd_hidden()
                a.display.draw.assert_called_once_with(False)

                # Back while OSD is closed (past grace) stops playback.
                t[0] += app_mod.BACK_GRACE + 0.1
                a.on_action(92, t[0], False)
                a.stop_playback.assert_called_once_with("back during playback")

    def test_dev_only_events_and_commands_stay_out_of_default_and_debug_logs(self):
        stubs = self._load_app()
        with mock.patch.dict(sys.modules, stubs):
            import app as app_mod

            tmp = Path(tempfile.mkdtemp())
            self.addCleanup(shutil.rmtree, tmp)
            path = tmp / "app.log"
            addon_log.open_log(str(path))
            self.addCleanup(addon_log.close_log)
            self.addCleanup(addon_log.set_debug, False)
            self.addCleanup(addon_log.set_dev, False)

            a = self._bare_app(app_mod)
            a.commands = {
                "ready": (lambda: None, False),
                "hidden": (lambda: None, False),
                "osd-on": (lambda: None, False),
            }
            a.publish = mock.Mock()
            a.on_display_window = mock.Mock()
            a.display.draw = mock.Mock()

            addon_log.set_debug(True)
            addon_log.set_dev(False)
            a.handle("fonts", ())
            a.handle("display-window", ("browse", 13000, "opened"))
            a.on_command({"cmd": "ready"}, lambda _: None)
            a.on_command({"cmd": "hidden"}, lambda _: None)
            a.on_command({"cmd": "osd-on"}, lambda _: None)

            addon_log.set_dev(True)
            a.handle("fonts", ())
            a.on_command({"cmd": "osd-on"}, lambda _: None)
            addon_log.close_log()

            lines = path.read_text(encoding="utf-8").splitlines()
            self.assertEqual(sum("command ready" in line for line in lines), 1)
            self.assertEqual(sum("command hidden" in line for line in lines), 0)
            self.assertEqual(sum("event display-window" in line for line in lines), 0)
            self.assertEqual(sum("event fonts" in line for line in lines), 1)
            self.assertEqual(sum("command osd-on" in line for line in lines), 1)

    def test_system_info_formats_available_fields(self):
        stubs = self._load_app()
        stubs["xbmc"].getInfoLabel = lambda label: "22.0-ALPHA2" if label == "System.BuildVersion" else ""
        addon_mock = mock.Mock()
        addon_mock.getAddonInfo.return_value = "0.1.5"
        stubs["xbmcaddon"].Addon = lambda *a: addon_mock
        with mock.patch.dict(sys.modules, stubs):
            import app as app_mod

            with mock.patch.object(app_mod, "_os_release_name", return_value="CoreELEC 22"), \
                 mock.patch.object(app_mod, "_device_model", return_value="Ugoos AM9 Pro"):
                self.assertEqual(
                    app_mod.system_info(),
                    "Kodi 22.0-ALPHA2 | display 0.1.5 | CoreELEC 22 | Ugoos AM9 Pro",
                )


if __name__ == "__main__":
    unittest.main()
