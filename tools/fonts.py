#!/usr/bin/env python3
"""Package the optional extra fonts: colour emoji and the scripts Inter lacks.

    tools/fonts.py <Inter font> <ZIP dir> <fonts.json> <download URL base>

Runs in the build container, which holds Debian's Noto fonts. Writes
oriel-app-fonts-<hash>.zip, holding faces.json, the font files and their
licenses, and fonts.json, which tells the add-on where to download the ZIP,
how to check it and which scripts it adds.

faces.json lists the faces in the order the app tries them. Each face has a
font file per weight and the code-point ranges it adds: those that Inter and
the faces before it lack. The CJK font comes in slices of SLICE characters,
so a title loads only the few it needs; the other fonts come whole, so
their shaping tables stay intact.

The ZIP depends only on the font files, so its name changes only when they do.
"""
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

from fontTools.ttLib import TTFont

NOTO = Path("/usr/share/fonts/truetype/noto")
CJK = Path("/usr/share/fonts/opentype/noto")
LICENSES = ("fonts-noto-color-emoji", "fonts-noto-cjk", "fonts-noto-core")
SLICE = 512

# (name, files by weight, collection index, sliced), in the order the app
# tries them, followed by the scripts that trigger the download offer.
FACES = (
    ("noto-color-emoji", {400: NOTO / "NotoColorEmoji.ttf"}, 0, False),
    # Every face in the collection maps the same characters; Japanese is first.
    ("noto-sans-cjk", {400: CJK / "NotoSansCJK-Regular.ttc", 700: CJK / "NotoSansCJK-Bold.ttc"}, 0, True),
    *((f"noto-sans-{script.lower()}",
       {400: NOTO / f"NotoSans{script}-Regular.ttf", 700: NOTO / f"NotoSans{script}-Bold.ttf"}, 0, False)
      for script in ("Thai", "Devanagari", "Bengali", "Gurmukhi", "Gujarati", "Oriya", "Tamil", "Telugu",
                     "Kannada", "Malayalam", "Sinhala", "Myanmar", "Khmer", "Ethiopic")),
)
SCRIPTS = ("Han", "Hiragana", "Katakana", "Hangul", "Thai", "Devanagari", "Bengali", "Gurmukhi", "Gujarati",
           "Oriya", "Tamil", "Telugu", "Kannada", "Malayalam", "Sinhala", "Myanmar", "Khmer", "Ethiopic")


def coverage(path, index=0):
    with TTFont(path, fontNumber=index, lazy=True) as font:
        return set(font.getBestCmap() or {})


def ranges(points):
    """[start, end] pairs from code points."""
    out = []
    for p in sorted(points):
        if out and p == out[-1][1] + 1:
            out[-1][1] = p
        else:
            out.append([p, p])
    return out


def subset(path, index, points, tmp):
    out = Path(tmp) / "slice"
    unicodes = ",".join(f"{a:X}-{b:X}" for a, b in ranges(points))
    subprocess.run(["hb-subset", f"--face-index={index}", f"--unicodes={unicodes}", "--layout-features=*",
                    f"--output-file={out}", str(path)], check=True)
    return out.read_bytes()


def build(inter_path, out, info_path, base):
    covered = coverage(inter_path)
    faces, files = [], {}
    with tempfile.TemporaryDirectory() as tmp:
        for name, by_weight, index, sliced in FACES:
            regular = by_weight[400]
            adds = sorted(coverage(regular, index) - covered)
            covered.update(adds)
            if not sliced:
                names = []
                for weight, path in by_weight.items():
                    file = f"{name}-{weight}{path.suffix}"
                    files[file] = path.read_bytes()
                    names.append(file)
                faces.append({"name": name, "files": names, "ranges": ranges(adds)})
                continue
            for n, at in enumerate(range(0, len(adds), SLICE)):
                part = adds[at:at + SLICE]
                names = []
                for weight, path in by_weight.items():
                    file = f"{name}-{n}-{weight}.otf"
                    files[file] = subset(path, index, part, tmp)
                    names.append(file)
                faces.append({"name": f"{name}-{n}", "files": names, "ranges": ranges(part)})
    licenses = "\n\n".join(f"{package}\n\n{Path(f'/usr/share/doc/{package}/copyright').read_text()}"
                           for package in LICENSES)
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        entries = {"faces.json": json.dumps({"faces": faces}).encode(), "LICENSE.txt": licenses.encode(), **files}
        for entry in sorted(entries):
            info = zipfile.ZipInfo(entry, (1980, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, entries[entry])
    data = buffer.getvalue()
    digest = hashlib.sha256(data).hexdigest()
    zip_name = f"oriel-app-fonts-{digest[:12]}.zip"
    out.mkdir(parents=True, exist_ok=True)
    (out / zip_name).write_bytes(data)
    info_path.write_text(json.dumps({"url": f"{base.rstrip('/')}/{zip_name}", "sha256": digest, "size": len(data),
                                     "scripts": list(SCRIPTS)}) + "\n")
    print(f"{out / zip_name}: {len(faces)} faces, {len(files)} files, {len(data) / 1e6:.1f} MB")


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4])
