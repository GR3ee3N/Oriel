#!/usr/bin/env python3
"""Copy the licenses of what the embedder links statically into an add-on's
LICENSES folder: the Rust standard library's, from the pinned toolchain, and
each crate's it depends on. Runs in the build container.

    tools/embedder_licenses.py <add-on dir>
"""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

EMBEDDER = Path(__file__).resolve().parent.parent / "embedder"
LICENSE_FILE = re.compile(r"^(?:licen[cs]e|copying|copyright|notice)(?:[-._].*)?$", re.I)


def main(addon):
    licenses = addon / "LICENSES"
    if licenses.exists():
        shutil.rmtree(licenses)
    sysroot = Path(subprocess.check_output(["rustc", "--print", "sysroot"], text=True, cwd=EMBEDDER).strip())
    shutil.copytree(sysroot / "share/doc/rust", licenses / "rust", ignore=shutil.ignore_patterns("README.md"))
    metadata = json.loads(subprocess.check_output(
        ["cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", "aarch64-unknown-linux-gnu"],
        cwd=EMBEDDER))
    for package in metadata["packages"]:
        if package["name"] == "oriel-app":
            continue
        crate = Path(package["manifest_path"]).parent
        found = [f for f in crate.iterdir() if f.is_file() and LICENSE_FILE.match(f.name)]
        if not found:
            sys.exit(f"no license file in {package['name']} {package['version']}")
        (licenses / "cargo" / package["name"]).mkdir(parents=True)
        for f in found:
            shutil.copy(f, licenses / "cargo" / package["name"] / f.name)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__.strip().splitlines()[-1].strip())
    main(Path(sys.argv[1]))
