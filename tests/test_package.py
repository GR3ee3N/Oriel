"""Release packaging: the ZIPs, addons.xml and the checks on them."""
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import package  # noqa: E402

ADDON = """<?xml version="1.0" encoding="UTF-8"?>
<addon id="{id}" name="App" version="{version}" provider-name="Oriel">
  <requires><import addon="vfs.oriel.display" version="{display}"/></requires>
  <extension point="xbmc.python.script" library="default.py"/>
  <extension point="xbmc.addon.metadata">
    <assets><icon>resources/icon.png</icon><fanart>resources/fanart.png</fanart></assets>
  </extension>
</addon>
"""


class PackageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.fonts = self.tmp / "fonts"
        self.fonts.mkdir()
        data = b"font zip"
        (self.fonts / "oriel-app-fonts-abc.zip").write_bytes(data)
        self.font_package = {"url": f"{package.RELEASES}/v1.0.0/oriel-app-fonts-abc.zip", "size": len(data),
                             "sha256": hashlib.sha256(data).hexdigest()}

    def addon(self, addon_id, version="1.0.0", display="0.1.4"):
        root = self.tmp / "out" / addon_id
        for name in package.REQUIRED + ("resources/icon.png", "resources/fanart.png"):
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            (root / name).write_bytes(b"x")
        for folder in package.REQUIRED_DIRS:
            path = root / folder / "file"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"x")
        (root / "addon.xml").write_text(ADDON.format(id=addon_id, version=version, display=display))
        (root / "resources/fonts.json").write_text(json.dumps(self.font_package))
        return root

    def run_package(self, *addons, version="1.0.0", display="0.1.4"):
        files = self.tmp / "files"
        package.package(list(addons), files, self.fonts)
        for addon in addons:
            package.validate(files, addon.name, version, display)
        return files

    def test_packages_both_apps(self):
        files = self.run_package(self.addon("script.oriel.oriel"), self.addon("script.oriel.dormer"))
        index = ET.parse(files / "addons.xml").getroot()
        self.assertEqual([a.get("id") for a in index], ["script.oriel.oriel", "script.oriel.dormer"])
        self.assertEqual(index.find("addon/extension/path").text, "script.oriel.oriel-1.0.0.zip")
        self.assertEqual(index.find("addon/extension/assets/icon").text, "script.oriel.oriel.icon.png")
        self.assertTrue((files / "oriel-app-fonts-abc.zip").exists())
        with zipfile.ZipFile(files / "script.oriel.oriel-1.0.0.zip") as archive:
            self.assertIn("script.oriel.oriel/bin/oriel-app", archive.namelist())

    def test_rejects_another_display_version(self):
        with self.assertRaises(SystemExit):
            self.run_package(self.addon("script.oriel.oriel", display="0.1.3"))

    def test_rejects_another_version(self):
        with self.assertRaises(SystemExit):
            self.run_package(self.addon("script.oriel.oriel", version="0.9.0"))

    def test_rejects_fonts_from_another_release(self):
        self.font_package["url"] = f"{package.RELEASES}/v0.9.0/oriel-app-fonts-abc.zip"
        with self.assertRaises(SystemExit):
            self.run_package(self.addon("script.oriel.oriel"))

    def test_rejects_missing_files(self):
        addon = self.addon("script.oriel.oriel")
        (addon / "THIRD-PARTY-NOTICES.txt").unlink()
        with self.assertRaises(SystemExit):
            self.run_package(addon)

    def test_rejects_empty_required_dir(self):
        for folder in package.REQUIRED_DIRS:
            with self.subTest(folder=folder):
                shutil.rmtree(self.tmp / "out", ignore_errors=True)
                shutil.rmtree(self.tmp / "files", ignore_errors=True)
                addon = self.addon("script.oriel.oriel")
                (addon / folder / "file").unlink()
                with self.assertRaises(SystemExit):
                    self.run_package(addon)


if __name__ == "__main__":
    unittest.main()
