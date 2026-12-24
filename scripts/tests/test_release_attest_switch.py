# SPDX-License-Identifier: GPL-3.0-or-later
"""The `attest` input of release-publish.yml.

GitHub refuses attestations to private repositories of an organization on some plans. A caller there sets `attest` to
false, and then no step may make, read or check an attestation: one step left without the condition fails the release
after the packages are signed."""
import re
import unittest
from pathlib import Path

WORKFLOW = Path(__file__).resolve().parents[2] / ".github" / "workflows" / "release-publish.yml"
TOUCHES_ATTESTATIONS = ("actions/attest", "gh attestation", "sigstore/cosign-installer")


def steps(text: str) -> dict[str, str]:
    """The text of each step of the workflow's jobs, by name."""
    parts = re.split(r"(?m)^      - name: ", text[text.index("\njobs:\n"):])
    return {part.split("\n", 1)[0].strip(): part for part in parts[1:]}


def condition(step: str) -> str:
    match = re.search(r"(?m)^        if: (.+)$", step)
    return match.group(1).strip() if match else ""


class ReleaseAttestSwitch(unittest.TestCase):
    def setUp(self) -> None:
        self.text = WORKFLOW.read_text(encoding="utf-8")

    def test_the_input_is_a_boolean_that_is_true_by_default(self) -> None:
        match = re.search(r"(?m)^      attest:\n((?:        .*\n)+)", self.text)
        self.assertIsNotNone(match, "release-publish.yml has no attest input")
        self.assertRegex(match.group(1), r"(?m)^        type: boolean$")
        self.assertRegex(match.group(1), r"(?m)^        default: true$")

    def test_every_attestation_step_asks_the_input(self) -> None:
        found = {name: condition(step) for name, step in steps(self.text).items()
                 if any(marker in step for marker in TOUCHES_ATTESTATIONS)}
        self.assertGreaterEqual(len(found), 5, found)
        for name, value in found.items():
            with self.subTest(step=name):
                self.assertTrue(value.startswith("inputs.attest"), f"{name!r} has the condition {value!r}")

    def test_a_run_without_attestations_says_so(self) -> None:
        self.assertIn("if: ${{ !inputs.attest }}", self.text)


if __name__ == "__main__":
    unittest.main()
