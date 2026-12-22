"""Keep media servers' backends apart from each other and from shared code."""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
BACKENDS = sorted(p.parent.name for p in ROOT.glob("backends/*/pubspec.yaml"))
SHARED = [p for d in ("packages", "addon") for s in ("dart", "py", "yaml") for p in ROOT.glob(f"{d}/**/*.{s}")]


def mentions(paths, pattern):
    return [
        f"{p.relative_to(ROOT)}:{n}: {line.strip()}"
        for p in paths
        for n, line in enumerate(p.read_text(encoding="utf-8").splitlines(), 1)
        if re.search(pattern, line, re.IGNORECASE)
    ]


class BoundaryTest(unittest.TestCase):
    def test_shared_code_names_no_server(self):
        self.assertTrue(BACKENDS and SHARED)
        names = "|".join(BACKENDS)
        self.assertEqual(mentions(SHARED, rf"(?<![a-z])({names})|oriel_({names})"), [])

    def test_backends_import_no_other_backend(self):
        for name in BACKENDS:
            others = "|".join(b for b in BACKENDS if b != name)
            files = [p for s in ("lib/**/*.dart", "pubspec.yaml") for p in (ROOT / "backends" / name).glob(s)]
            self.assertEqual(mentions(files, rf"oriel_({others}|ui)\b|backends/({others})\b"), [])


if __name__ == "__main__":
    unittest.main()
