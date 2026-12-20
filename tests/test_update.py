import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "scripts/update.py"


class IncrementalSelection(unittest.TestCase):
    def test_stale_recipe_does_not_rebuild_already_published_release(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name, kind in [("editor", "vscode"), ("manual", "none"), ("first", "none")]:
                folder = root / "pkgs" / name
                folder.mkdir(parents=True)
                (folder / "PKGBUILD").write_text("pkgver=1.0.0\npkgrel=1\n")
                (folder / "update.json").write_text(json.dumps({"type": kind}))
            (root / "versions.json").write_text(json.dumps({
                "editor": "1.1.0-1", "manual": "1.0.0-1",
            }))

            def compare(cmd, *, text):
                self.assertEqual(cmd[0], "vercmp")
                left, right = (tuple(int(x) for x in v.replace("-", ".").split(".")) for v in cmd[1:])
                return str((left > right) - (left < right))

            old = Path.cwd()
            os.chdir(root)
            try:
                with contextlib.redirect_stdout(io.StringIO()), patch(
                        "urllib.request.urlopen", return_value=io.StringIO('["1.1.0"]')), patch(
                        "subprocess.check_output", side_effect=compare):
                    runpy.run_path(str(SCRIPT))
                self.assertEqual((root / "build-list.txt").read_text(), "first\n")
                (root / "pkgs/manual/PKGBUILD").write_text("pkgver=1.0.0\npkgrel=2\n")
                with contextlib.redirect_stdout(io.StringIO()), patch(
                        "urllib.request.urlopen", return_value=io.StringIO('["1.2.0"]')), patch(
                        "subprocess.check_output", side_effect=compare):
                    runpy.run_path(str(SCRIPT))
                self.assertEqual((root / "build-list.txt").read_text(), "editor\nfirst\nmanual\n")
            finally:
                os.chdir(old)


if __name__ == "__main__":
    unittest.main()
