# SPDX-License-Identifier: GPL-3.0-or-later
"""Runs current_pr_body.sh with a stand-in for gh, and checks that the policy-checks action uses it."""
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_retry import BASH

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = (ROOT / "scripts/current_pr_body.sh").as_posix()
ACTION = (ROOT / "actions/policy-checks/action.yml").read_text(encoding="utf-8")


@unittest.skipUnless(BASH, "needs bash")
class CurrentPrBody(unittest.TestCase):
    def body(self, gh: str, args: str = "owner/repo 7"):
        """The script's result, with a function in place of gh and "from the event" as the event's body."""
        with tempfile.TemporaryDirectory() as tmp:
            done = subprocess.run(
                [BASH, "-c", f'gh() {{ {gh}; }}; export -f gh; PR_BODY="from the event" bash "{SCRIPT}" {args}'],
                cwd=tmp, capture_output=True, text=True, check=False)
        self.assertEqual(done.returncode, 0, done.stderr)
        return done

    def test_the_current_body_wins(self):
        done = self.body("printf 'Fixed.\\n\\nSecond.'")
        self.assertEqual((done.stdout, done.stderr), ("Fixed.\n\nSecond.", ""))

    def test_it_asks_for_the_pull_request(self):
        self.assertIn("api repos/owner/repo/pulls/7 ", self.body('echo "$@"').stdout)

    def test_a_body_that_is_now_empty_stays_empty(self):
        done = self.body("true")
        self.assertEqual((done.stdout, done.stderr), ("", ""))

    def test_an_api_error_falls_back_to_the_event(self):
        done = self.body("echo '{\"message\":\"Forbidden\"}'; return 1")
        self.assertEqual(done.stdout, "from the event")
        self.assertIn("::warning", done.stderr)

    def test_no_number_falls_back_without_a_call(self):
        done = self.body("echo called", "owner/repo ''")
        self.assertEqual(done.stdout, "from the event")

    def test_the_action_uses_it(self):
        self.assertIn('current_pr_body.sh" "$GITHUB_REPOSITORY" "$PR_NUMBER"', ACTION)
        self.assertIn("PR_NUMBER: ${{ github.event.pull_request.number }}", ACTION)


if __name__ == "__main__":
    unittest.main()
