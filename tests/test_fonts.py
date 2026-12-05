"""The optional font download."""
import hashlib
import io
import json
from pathlib import Path
import shutil
import sys
import tempfile
import threading
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "addon"))
from fonts import Fonts  # noqa: E402


class FontsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr("faces.json", json.dumps({"faces": []}))
            archive.writestr("LICENSE.txt", "licenses")
        data = buffer.getvalue()
        (self.tmp / "fonts.zip").write_bytes(data)
        self.package = {"url": (self.tmp / "fonts.zip").as_uri(), "size": len(data),
                        "sha256": hashlib.sha256(data).hexdigest(), "scripts": []}
        self.data = self.tmp / "data"
        self.webkit = self.data / "files" / "fonts"
        self.webkit.mkdir(parents=True)
        (self.webkit / "noto.woff2").write_bytes(b"woff2")
        self.messages = []

    def fonts(self, package=None):
        path = self.tmp / "fonts.json"
        path.write_text(json.dumps(package or self.package))
        self.done = threading.Event()
        self.subject = Fonts(str(path), str(self.data), self.changed, self.messages.append)
        return self.subject

    def changed(self):
        if self.subject.state()["status"] != "downloading":
            self.done.set()

    def test_existing_webkit_fonts_wait_for_an_explicit_download(self):
        fonts = self.fonts()
        self.assertEqual(fonts.state()["status"], "missing")
        self.assertFalse((self.data / "fonts").exists())
        self.assertTrue(fonts.install())
        self.assertTrue(self.done.wait(5))
        self.assertEqual(fonts.state()["status"], "installed")
        self.assertTrue((self.data / "fonts" / "faces.json").exists())
        self.assertTrue((self.webkit / "noto.woff2").exists())

    def test_failed_download(self):
        fonts = self.fonts({**self.package, "sha256": "0" * 64})
        self.assertTrue(fonts.install())
        self.assertTrue(self.done.wait(5))
        self.assertEqual(fonts.state()["status"], "failed")
        self.assertFalse((self.data / "fonts").exists())

    def test_stop_prevents_new_install_and_restores_interrupted_old_folder(self):
        fonts = self.fonts()
        self.assertTrue(fonts.install())
        self.assertTrue(self.done.wait(5))
        fonts.stop()
        self.assertFalse(fonts.install())
        # Simulate an upgrade interrupted right after moving fonts -> fonts.old.
        (self.data / "fonts").rename(self.data / "fonts.old")
        recovered = self.fonts()
        self.assertEqual(recovered.state()["status"], "installed")
        self.assertTrue((self.data / "fonts" / "faces.json").exists())
        self.assertFalse((self.data / "fonts.old").exists())


if __name__ == "__main__":
    unittest.main()
