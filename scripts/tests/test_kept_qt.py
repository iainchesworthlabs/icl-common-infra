# SPDX-License-Identifier: GPL-3.0-or-later
"""kept_qt.py: the second job on a self-hosted runner uses the Qt kit of the first."""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "kept_qt.py"


class KeptQt(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name).resolve()
        self.set = self.home / "env"
        self.path = self.home / "path"

    def run_script(self, *arguments, **more):
        environment = os.environ | {"HOME": str(self.home), "USERPROFILE": str(self.home), "GITHUB_ENV": str(self.set),
                                    "GITHUB_PATH": str(self.path), "PKG_CONFIG_PATH": "before"} | more
        output = subprocess.run([sys.executable, str(SCRIPT), *arguments], env=environment, check=True,
                                capture_output=True, text=True).stdout
        return dict(line.split("=", 1) for line in output.splitlines())

    def find(self, version="6.12.1", modules="qtquick3d qtshadertools"):
        return self.run_script("find", version, modules)

    def install(self, **request):
        """What install-qt-action does, then the step that keeps the kit."""
        folder = Path(self.find(**request)["dir"])
        kit = folder / "Qt/6.12.1/gcc_64"
        (kit / "bin").mkdir(parents=True)
        (kit / "bin/qmake").write_text("qmake")
        self.run_script("keep", str(folder), QT_ROOT_DIR=str(kit))
        return kit

    def test_the_second_job_uses_the_kit(self):
        self.assertEqual(self.find()["kept"], "false")
        self.assertFalse(self.set.exists())
        kit = self.install()
        self.assertEqual(self.find(modules="qtshadertools qtquick3d")["kept"], "true")
        values = dict(line.split("=", 1) for line in self.set.read_text().splitlines())
        self.assertEqual(values["QT_ROOT_DIR"], str(kit))
        self.assertEqual(values["QML2_IMPORT_PATH"], str(kit / "qml"))
        if sys.platform != "win32":
            self.assertEqual(values["PKG_CONFIG_PATH"], f"before:{kit}/lib/pkgconfig")
        self.assertEqual(self.path.read_text(), f"{kit / 'bin'}\n")

    def test_different_modules_are_a_different_kit(self):
        self.install()
        self.assertEqual(self.find(modules="")["kept"], "false")
        self.assertEqual(self.find()["kept"], "true")

    def test_a_kit_with_a_missing_file_is_installed_again(self):
        kit = self.install()
        (kit / "bin/qmake").unlink()
        self.assertEqual(self.find()["kept"], "false")
        self.assertFalse(kit.exists())

    def test_an_installation_that_did_not_finish(self):
        partial = Path(self.find()["dir"]) / "Qt"
        partial.mkdir(parents=True)
        self.assertEqual(self.find()["kept"], "false")
        self.assertFalse(partial.exists())

    def test_an_unused_kit_is_deleted(self):
        old = self.install()
        os.utime(old.parents[2] / "kit.json", (0, 0))
        self.find(version="6.13.0")
        self.assertFalse(old.exists())


if __name__ == "__main__":
    unittest.main()
