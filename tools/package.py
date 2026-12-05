#!/usr/bin/env python3
"""Package built add-ons as ZIPs, one Kodi index and SHA-256 checksums.

    tools/package.py <files dir> <version> <display version> <fonts dir> <add-on dir>...

Release assets share one directory, and addons.xml lists every add-on in it.
Each add-on's <path> in addons.xml is its ZIP's name, and its artwork sits
beside it as <id>.<name>, so Kodi finds both. The font ZIP named by the
add-ons' resources/fonts.json joins them from the fonts dir; every app
downloads the same one.
"""
import hashlib
import json
from pathlib import Path
import shutil
import sys
import xml.etree.ElementTree as ET
import zipfile

RELEASES = "https://github.com/GR3ee3N/Oriel/releases/download"
REQUIRED = ("addon.xml", "default.py", "LICENSE.txt", "THIRD-PARTY-NOTICES.txt", "resources/mark.png",
            "resources/fonts.json", "bin/oriel-app", "bin/libflutter_engine.so", "app/app.so", "app/icudtl.dat",
            "lib/app.py")
REQUIRED_DIRS = ("LICENSES", "app/flutter_assets")


def package(addon_dirs, files, fonts_dir):
    files.mkdir(parents=True)
    addons = ET.Element("addons")
    names = ["addons.xml"]
    for addon in addon_dirs:
        element = ET.parse(addon / "addon.xml").getroot()
        addon_id = element.get("id")
        zip_name = f"{addon_id}-{element.get('version')}.zip"
        with zipfile.ZipFile(files / zip_name, "w", zipfile.ZIP_DEFLATED) as archive:
            for path in sorted(addon.rglob("*")):
                archive.write(path, f"{addon_id}/{path.relative_to(addon).as_posix()}")
        metadata = element.find('extension[@point="xbmc.addon.metadata"]')
        ET.SubElement(metadata, "path").text = zip_name
        for asset in metadata.find("assets"):
            flat = f"{addon_id}.{Path(asset.text).name}"
            shutil.copy(addon / asset.text, files / flat)
            asset.text = flat
        addons.append(element)
        names.append(zip_name)
        fonts = font_zip(addon)
        shutil.copy(fonts_dir / fonts, files / fonts)
    ET.indent(addons)
    ET.ElementTree(addons).write(files / "addons.xml", encoding="UTF-8", xml_declaration=True)
    for name in names:
        digest = hashlib.sha256((files / name).read_bytes()).hexdigest()
        (files / f"{name}.sha256").write_text(f"{digest}  {name}\n")


def font_zip(addon):
    return json.loads((addon / "resources/fonts.json").read_text())["url"].rsplit("/", 1)[1]


def require(condition, message):
    if not condition:
        raise SystemExit(f"package: {message}")


def validate(files, addon_id, version, display):
    zip_name = f"{addon_id}-{version}.zip"
    require((files / zip_name).is_file(), f"no {zip_name}: {addon_id} has another version")
    for name in (zip_name, "addons.xml"):
        digest = (files / f"{name}.sha256").read_text().split()[0]
        require(digest == hashlib.sha256((files / name).read_bytes()).hexdigest(), f"{name}.sha256 does not match")
    with zipfile.ZipFile(files / zip_name) as archive:
        names = set(archive.namelist())
        for name in REQUIRED:
            require(f"{addon_id}/{name}" in names, f"{zip_name} has no {name}")
        for folder in REQUIRED_DIRS:
            prefix = f"{addon_id}/{folder}/"
            require(any(n.startswith(prefix) and not n.endswith("/") for n in names),
                    f"{zip_name} has no files in {folder}/")
        addon = ET.fromstring(archive.read(f"{addon_id}/addon.xml"))
        fonts = json.loads(archive.read(f"{addon_id}/resources/fonts.json"))
    require(addon.get("id") == addon_id and addon.get("version") == version, f"{zip_name}: wrong id or version")
    require(addon.find("requires/import[@addon='vfs.oriel.display']").get("version") == display,
            f"{zip_name}: wrong display add-on version")
    entry = ET.parse(files / "addons.xml").getroot().find(f"addon[@id='{addon_id}']")
    require(entry.findtext("extension/path") == zip_name, f"addons.xml points {addon_id} to another ZIP")
    for asset in entry.find("extension/assets"):
        require((files / asset.text).is_file(), f"no {asset.text}")
    base, font_name = fonts["url"].rsplit("/", 1)
    require(base == f"{RELEASES}/v{version}", f"{addon_id}'s fonts.json points outside this release")
    data = (files / font_name).read_bytes()
    require(len(data) == fonts["size"] and hashlib.sha256(data).hexdigest() == fonts["sha256"],
            f"{font_name} does not match fonts.json")


def main():
    if len(sys.argv) < 6:
        raise SystemExit(__doc__.split("\n\n")[1])
    files, version, display, fonts_dir = Path(sys.argv[1]), sys.argv[2], sys.argv[3], Path(sys.argv[4])
    addons = [Path(arg) for arg in sys.argv[5:]]
    package(addons, files, fonts_dir)
    for addon in addons:
        validate(files, ET.parse(addon / "addon.xml").getroot().get("id"), version, display)


if __name__ == "__main__":
    main()
