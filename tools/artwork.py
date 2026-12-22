#!/usr/bin/env python3
# /// script
# dependencies = ["resvg-py==0.5.0", "Pillow==12.3.0"]
# ///
"""Export the PNGs Kodi & Flutter use from the SVGs in artwork/."""

from io import BytesIO
from pathlib import Path
import xml.etree.ElementTree as ET

from PIL import Image
import resvg_py

ROOT = Path(__file__).resolve().parents[1]
ART = ROOT / "artwork"


def export(svg, output, size, mode, scale):
    # Supersample the curves & diagonal edges at small icon sizes.
    png = resvg_py.svg_to_bytes(svg_string=svg, resources_dir=str(ART), width=size[0] * scale)
    with Image.open(BytesIO(png)) as image:
        image.convert(mode).resize(size, Image.Resampling.LANCZOS).save(output)


def render(app):
    logo = ART / f"{app.name}.svg"
    source = logo.read_text(encoding="utf-8")
    colour = ET.fromstring(source).attrib["color"]
    output = app / "addon/resources"
    output.mkdir(parents=True, exist_ok=True)
    export(source, output / "mark.png", (168, 168), "RGBA", 4)

    for name, size in (("icon", (512, 512)), ("fanart", (1920, 1080))):
        template = ET.parse(ART / f"{name}.svg").getroot()
        template.set("color", colour)
        template.find("{http://www.w3.org/2000/svg}image").set("{http://www.w3.org/1999/xlink}href", logo.name)
        export(ET.tostring(template, encoding="unicode"), output / f"{name}.png", size, "RGB", 2)


if __name__ == "__main__":
    for manifest in sorted((ROOT / "apps").glob("*/addon/addon.xml")):
        render(manifest.parents[1])
