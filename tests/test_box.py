"""Unit tests for the box driver's log reading & arguments. Driving an app needs a box."""
import contextlib
import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools/box"))

import drive  # noqa: E402

START = "addon: start script.oriel.oriel 1.0"


class AppLogTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "app.log"

    def write(self, *lines, mode="a", end="\n"):
        with open(self.path, mode) as f:
            f.write("\n".join(lines) + end)

    def open(self):
        log = drive.AppLog(self.path)
        self.addCleanup(lambda: log.file.close())
        return log

    def test_follows_new_lines_partial_lines_and_the_next_launch(self):
        self.write(f"10.0 {START}", "11.0 dart: focus: One", "Traceback:", "  detail")
        log = self.open()
        self.assertEqual(log.entries[-1], (11.0, "dart: focus: One\nTraceback:\n  detail"))
        self.write("12.0 dart: focus: Tw", end="")
        log.poll()
        self.assertEqual(log.last(drive.FOCUS)[0], 11.0)
        self.write("o")
        log.poll()
        self.assertEqual(log.last(drive.FOCUS), (12.0, "Two"))
        os.replace(self.path, self.path.with_name("app.old.log"))
        self.write(f"20.0 {START}", "21.0 dart: focus: Three")
        log.poll()
        self.assertEqual([t for t, _ in log.entries], [20.0, 21.0])

    def test_reads_both_halves_of_a_run_whose_log_rotated(self):
        self.write("5.0 dart: focus: Earlier run", f"10.0 {START}", "11.0 dart: session: Test on Den via http://x (local)")
        os.replace(self.path, self.path.with_name("app.old.log"))
        self.write("12.0 dart: focus: One")
        log = self.open()
        self.assertEqual([t for t, _ in log.entries], [10.0, 11.0, 12.0])
        self.assertEqual(log.session(), "Test on Den via http://x (local)")

    def test_a_session_error_is_not_a_session(self):
        self.write(f"10.0 {START}", "11.0 dart: session: GET /Users/Me: HTTP 502")
        self.assertIsNone(self.open().session())


class BoxTest(unittest.TestCase):
    def box(self, session, profile="Test"):
        box = drive.Box.__new__(drive.Box)
        box.profile = profile
        box.stop_playback = mock.Mock()
        self.enterContext(mock.patch.object(drive.Box, "log", mock.Mock(session=lambda: session)))
        return box

    def test_closes_the_app_when_another_profile_is_signed_in(self):
        with mock.patch.object(drive, "close_app") as close:
            for session in (None, "Test on Den via http://x (local)"):
                self.box(session).check_session()
            close.assert_not_called()
            for session in ("Sam on Den via http://x (local)", "Test 2 on Den via http://x (local)"):
                with self.assertRaisesRegex(drive.BoxError, "not Test"):
                    self.box(session).check_session()
            self.assertEqual(close.call_count, 2)

    def test_start_without_build_unmounts_previous_test_build_and_claim_close(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            addons, data, builds = root / "addons", root / "data", root / "builds"
            addon_dir, build_dir = addons / "script.oriel.oriel", builds / "script.oriel.oriel"
            for d in (addon_dir, build_dir):
                d.mkdir(parents=True)
                (d / "addon.xml").write_text("<addon/>")
            mounted = {}
            running_app = [None]

            class FakeLog:
                entries = [(1.0, f"{START}"), (2.0, "dart: session: Test on Den via http://x (local)"), (3.0, "dart: focus: Home")]

                def poll(self):
                    pass

                def since(self, _):
                    return self.entries

                def last(self, _, since=0.0):
                    return (3.0, "Home")

                def session(self):
                    return "Test on Den via http://x (local)"

            def kodi_call(method, _=None):
                if method == "Addons.ExecuteAddon":
                    running_app[0] = "oriel"

            with contextlib.ExitStack() as stack:
                stack.enter_context(mock.patch.object(drive, "ADDONS", addons))
                stack.enter_context(mock.patch.object(drive, "ADDON_DATA", data))
                stack.enter_context(mock.patch.object(drive, "ROOT", root))
                stack.enter_context(mock.patch.object(drive, "BUILDS", builds))
                stack.enter_context(mock.patch.object(drive, "LEASE", root / "lease"))
                stack.enter_context(mock.patch.object(drive, "STATE", root / "state.json"))
                stack.enter_context(mock.patch.object(drive, "KODI_LOG", root / "kodi.log"))
                stack.enter_context(mock.patch.object(drive, "Kodi", return_value=mock.Mock(window=lambda: drive.KODI_HOME, call=kodi_call)))
                stack.enter_context(mock.patch.object(drive, "mount", side_effect=lambda s, d: mounted.__setitem__(Path(d), Path(s))))
                unmount = stack.enter_context(mock.patch.object(drive, "unmount", side_effect=lambda d: mounted.pop(Path(d), None)))
                stack.enter_context(mock.patch.object(drive.Box, "mounts", staticmethod(lambda: list(mounted.keys()))))
                stack.enter_context(mock.patch.object(drive.Box, "running", staticmethod(lambda: running_app[0])))
                stack.enter_context(mock.patch.object(drive.Box, "benchmarking", staticmethod(lambda: False)))
                stack.enter_context(mock.patch.object(drive.Box, "players", lambda self: []))
                stack.enter_context(mock.patch.object(drive.Box, "watch", lambda self: None))
                close = stack.enter_context(mock.patch.object(drive.Box, "close", side_effect=lambda: running_app.__setitem__(0, None)))
                stack.enter_context(mock.patch.object(drive.Box, "wait_for_home", lambda self, log: None))
                stack.enter_context(mock.patch.object(drive.Box, "report", lambda self: None))
                stack.enter_context(mock.patch.object(drive.Box, "build", lambda self, app: "test"))
                stack.enter_context(mock.patch.object(drive.Box, "focus", lambda self: "Home"))
                stack.enter_context(mock.patch.object(drive.Box, "log_of", lambda self, app: FakeLog()))

                stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
                box = drive.Box(profile="Test", owner="me@host")
                box.do_start("oriel", "--build")
                self.assertIn(addon_dir, mounted)
                box.do_claim("--close")
                self.assertEqual(close.call_count, 2)
                box.do_start("oriel")
                self.assertNotIn(addon_dir, mounted)
                unmount.assert_called_once_with(addon_dir)


class BoxShellTest(unittest.TestCase):
    BOX_SH = str(Path(__file__).resolve().parent.parent / "tools/box.sh")

    def run_box(self, args, *, ssh_script, rsync_script=None):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            events = tmp_path / "events.log"
            ssh = tmp_path / "ssh"
            ssh.write_text(ssh_script.format(events=repr(str(events)), tmp=repr(str(tmp_path))))
            ssh.chmod(0o755)
            rsync = tmp_path / "rsync"
            rsync.write_text((rsync_script or (
                "#!/usr/bin/env python3\nimport sys\n"
                "open({events}, 'a').write('RSYNC: ' + ' '.join(sys.argv[1:]) + '\\n')\n"
            )).format(events=repr(str(events)), tmp=repr(str(tmp_path))))
            rsync.chmod(0o755)
            env = dict(os.environ, PATH=f"{tmp}:{os.environ['PATH']}", BOX="stub@box", PROFILE="Test")
            res = subprocess.run([self.BOX_SH, *args], env=env, capture_output=True, text=True)
            log = events.read_text().splitlines() if events.exists() else []
            return res, log

    def test_run_script_named_drive_py_does_not_clobber_driver(self):
        with tempfile.TemporaryDirectory() as tmp:
            user_script = Path(tmp) / "drive.py"
            user_script.write_text("print('USER_SCRIPT_RAN')\n")
            ssh_script = (
                "#!/usr/bin/env python3\nimport subprocess, sys\n"
                "cmd = sys.argv[-1].replace('/tmp/oriel-box', {tmp})\n"
                "cmd = cmd.replace('exec python3 drive.py', 'exec python3 -c \"import pathlib, sys; print(pathlib.Path(sys.argv[1]).read_text().strip(), sys.argv[2:])\" drive.py')\n"
                "sys.exit(subprocess.run(['/bin/sh', '-c', cmd]).returncode)\n"
            )
            res, _ = self.run_box(["run", str(user_script)], ssh_script=ssh_script)
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertNotIn("USER_SCRIPT_RAN", res.stdout)
            self.assertIn("run/drive.py", res.stdout)

    def test_failed_shot_does_not_rsync_and_preserves_exit_code(self):
        ssh_fail = (
            "#!/usr/bin/env python3\nimport sys\n"
            "open({events}, 'a').write('SSH\\n')\n"
            "sys.exit(255)\n"
        )
        res, log = self.run_box(["start", "oriel", "+", "shot", "home"], ssh_script=ssh_fail)
        self.assertEqual(res.returncode, 255)
        self.assertEqual(log, ["SSH"])

    def test_midrun_shot_rsyncs_only_its_own_dir_and_keeps_drive_status(self):
        ssh_midfail = (
            "#!/usr/bin/env python3\nimport re, sys\n"
            "cmd = sys.argv[-1]\n"
            "m = re.search(r\"SHOT_DIR='([^']+)'\", cmd)\n"
            "open({events}, 'a').write('SHOT_DIR=' + (m.group(1) if m else '') + '\\n')\n"
            "print('  shot: before.png', flush=True)\n"
            "sys.exit(1)\n"
        )
        res, log = self.run_box(["start", "oriel", "+", "shot", "before", "+", "keys", "down"], ssh_script=ssh_midfail)
        self.assertEqual(res.returncode, 1)
        shot_dir = log[0].split("=", 1)[1]
        self.assertTrue(shot_dir)
        self.assertEqual(len(log), 2)
        self.assertIn(f"stub@box:/tmp/oriel-box/shots/{shot_dir}/", log[1])

    def test_try_force_stays_within_try_step_and_closes_before_rsync(self):
        cache_addon = Path(__file__).resolve().parent.parent / ".cache/out/script.oriel.oriel/addon.xml"
        if not cache_addon.exists():
            self.skipTest("no built oriel add-on in .cache/out")
        ssh_log = (
            "#!/usr/bin/env python3\nimport sys\n"
            "open({events}, 'a').write('SSH: ' + sys.argv[-1].splitlines()[-1].strip() + '\\n')\n"
        )
        res, log = self.run_box(["try", "oriel", "+", "done", "--force"], ssh_script=ssh_log)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("'claim' '--close'", log[0])
        self.assertNotIn("'--force'", log[0])
        self.assertTrue(log[1].startswith("RSYNC: -rlc --delete "))
        self.assertIn("'start' 'oriel' '--build' '+' 'done' '--force'", log[2])

        res2, log2 = self.run_box(["try", "oriel", "--force", "+", "done"], ssh_script=ssh_log)
        self.assertEqual(res2.returncode, 0, res2.stderr)
        self.assertIn("'claim' '--close' '--force'", log2[0])


class ArgumentsTest(unittest.TestCase):
    def test_steps_and_keys(self):
        self.assertEqual(drive.split_steps(["keys", "up", "+", "stop", "+"]), [["keys", "up"], ["stop"]])
        self.assertEqual(drive.expand_keys(["down*2", "wait:0.5", "7"]), ["down", "down", "wait:0.5", "7"])
        for bad in ("sideways", "wait:", "12"):
            with self.subTest(bad), self.assertRaises(drive.BoxError):
                drive.expand_keys([bad])

    def test_seconds(self):
        self.assertEqual([drive.parse_seconds(x) for x in ("90", "1:30", "1:00:02.5")], [90, 90, 3602.5])

    def test_clean_drops_queries_and_ids(self):
        self.assertEqual(
            drive.clean("GET http://127.0.0.1:1/@2/start.mkv?X-Token=abc&b=1 session 7718a23c-85cd-45b7-a964-f91089a2dde7"),
            "GET http://127.0.0.1:1/@2/start.mkv?… session …")
        self.assertEqual(len(drive.clean("x" * 500)), drive.LINE_WIDTH)
        self.assertEqual(drive.clean("dart: focus: Who? Me"), "dart: focus: Who? Me")


if __name__ == "__main__":
    unittest.main()
