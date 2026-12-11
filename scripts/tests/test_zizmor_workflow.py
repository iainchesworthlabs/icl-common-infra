# SPDX-License-Identifier: GPL-3.0-or-later
"""Runs the script of the "Run zizmor" step of the reusable zizmor.yml, with stand-ins for zizmor,
pip and sleep, to check which exit statuses are tried again."""
import re
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

from test_retry import BASH

ROOT = Path(__file__).resolve().parents[2]
TEXT = (ROOT / ".github/workflows/zizmor.yml").read_text(encoding="utf-8")

# `zizmor --version` succeeds; each audit run takes the next status from $STATUSES.
STUBS = """\
python3() { :; }
sleep() { echo "$1" >> waits; }
zizmor() {
  if [ "$1" = "--version" ]; then return 0; fi
  echo run >> runs
  local statuses=($STATUSES)
  return "${statuses[$(($(wc -l < runs) - 1))]}"
}
"""


def run_script() -> str:
    match = re.search(r"(?ms)^      - name: Run zizmor\n.*?^        run: \|\n(.*)", TEXT)
    assert match, "no `Run zizmor` step"
    return textwrap.dedent(match.group(1))


@unittest.skipUnless(BASH, "needs bash")
class RunZizmor(unittest.TestCase):
    def audit(self, *statuses):
        """The step's result, the number of audit runs and the waits between them."""
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "step.sh"
            script.write_text(STUBS + run_script(), encoding="utf-8", newline="\n")
            env_line = f'STATUSES="{" ".join(map(str, statuses))}" MIN_SEVERITY=medium REQUIREMENTS=none'
            done = subprocess.run(
                [BASH, "-c", f"{env_line} bash -e -o pipefail step.sh"],
                cwd=tmp, capture_output=True, text=True, check=False,
            )
            runs = (Path(tmp) / "runs").read_text().split()
            waits_file = Path(tmp) / "waits"
            waits = waits_file.read_text().split() if waits_file.exists() else []
            return done, len(runs), waits

    def test_a_clean_run_runs_once(self):
        done, runs, waits = self.audit(0)
        self.assertEqual((done.returncode, runs, waits), (0, 1, []), done.stderr)

    def test_findings_are_not_tried_again(self):
        for status in (11, 12, 13, 14):
            done, runs, waits = self.audit(status)
            self.assertEqual((done.returncode, runs, waits), (status, 1, []), done.stderr)

    def test_other_errors_are_not_tried_again(self):
        for status in (2, 3):
            done, runs, _ = self.audit(status)
            self.assertEqual((done.returncode, runs), (status, 1), done.stderr)

    def test_a_run_that_did_not_complete_is_tried_again(self):
        done, runs, waits = self.audit(1, 0)
        self.assertEqual((done.returncode, runs, waits), (0, 2, ["60"]), done.stderr)
        self.assertIn("::warning title=zizmor::", done.stdout)

    def test_findings_after_a_retry_still_fail(self):
        done, runs, _ = self.audit(1, 14)
        self.assertEqual((done.returncode, runs), (14, 2), done.stderr)

    def test_gives_up_after_three_runs(self):
        done, runs, waits = self.audit(1, 1, 1)
        self.assertEqual((done.returncode, runs, waits), (1, 3, ["60", "120"]), done.stderr)


if __name__ == "__main__":
    unittest.main()
