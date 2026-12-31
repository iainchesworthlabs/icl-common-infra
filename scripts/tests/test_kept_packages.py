# SPDX-License-Identifier: GPL-3.0-or-later
"""kept_packages.sh: a self-hosted runner that has the packages does not download them again."""
import hashlib
import os
import re
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
INSTALLERS = {"setup-gcc": "install-gcc.sh", "setup-llvm": "install-llvm.sh", "setup-qt": "install-deps.sh"}
DPKG = """#!/usr/bin/env bash
shift 2
for name in "$@"; do
    if [ "$name" = "$MISSING" ]; then exit 1; fi
    if [ "$name" = "$REMOVED" ]; then echo config-files; else echo installed; fi
done
"""


@unittest.skipIf(sys.platform == "win32", "the packages are Linux packages")
class KeptPackages(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.debs = self.root / "debs"
        self.debs.mkdir()
        self.installer = self.root / "install.sh"
        self.installer.write_text("echo install\n")
        (self.root / "dpkg-query").write_text(DPKG)
        (self.root / "dpkg-query").chmod(0o755)
        self.mark = self.debs / ".installed"
        self.write_mark()

    def write_mark(self):
        """The same lines as the install scripts write."""
        (self.debs / "one.deb").touch()
        digest = hashlib.sha256(self.installer.read_bytes()).hexdigest()
        self.mark.write_text(f"{digest}  -\ngcc-16\ng++-16\n")

    def ask(self, runner="self-hosted", missing="", removed=""):
        environment = os.environ | {"PATH": f"{self.root}:{os.environ['PATH']}", "RUNNER_ENVIRONMENT": runner,
                                    "MISSING": missing, "REMOVED": removed}
        command = ["bash", str(ROOT / "scripts/kept_packages.sh"), str(self.debs), str(self.installer)]
        return subprocess.run(command, env=environment, check=True, capture_output=True, text=True).stdout.strip()

    def test_all_packages_are_there(self):
        self.assertEqual(self.ask(), "kept=true")
        self.assertTrue((self.debs / "one.deb").exists())

    def test_a_package_is_not_there(self):
        for state in ({"missing": "g++-16"}, {"removed": "gcc-16"}):
            with self.subTest(state):
                self.write_mark()
                self.assertEqual(self.ask(**state), "kept=false")
                self.assertEqual(list(self.debs.iterdir()), [])

    def test_the_mark_is_too_old(self):
        old = time.time() - 8 * 24 * 3600
        os.utime(self.mark, (old, old))
        self.assertEqual(self.ask(), "kept=false")

    def test_the_install_script_changed(self):
        self.installer.write_text("echo one more package\n")
        self.assertEqual(self.ask(), "kept=false")

    def test_no_earlier_job(self):
        self.mark.unlink()
        self.assertEqual(self.ask(), "kept=false")

    def test_a_github_runner_keeps_its_files(self):
        self.assertEqual(self.ask(runner="github-hosted"), "kept=false")
        self.assertTrue((self.debs / "one.deb").exists())

    def test_the_actions_use_the_answer(self):
        for action, installer in INSTALLERS.items():
            with self.subTest(action):
                text = (ROOT / "actions" / action / "action.yml").read_text(encoding="utf-8")
                script = (ROOT / "actions" / action / installer).read_text(encoding="utf-8")
                self.assertIn(f'kept_packages.sh" "$DEB_DIR" "$GITHUB_ACTION_PATH/{installer}"', text)
                restore = re.search(r"- name: Restore the package cache\n.*\n      if: (.*)", text).group(1)
                self.assertIn("steps.kept.outputs.kept != 'true'", restore)
                self.assertIn('{ sha256sum < "$0"; printf \'%s\\n\' "${PACKAGES[@]}"; } > "$DEB_DIR/.installed"', script)


if __name__ == "__main__":
    unittest.main()
