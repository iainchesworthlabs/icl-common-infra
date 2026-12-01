"""Guards on the conditions of the reusable workflows.

GitHub compares values of different types as numbers, and both an unset value and `false` become 0.
So `matrix.x != false` is false when a leg leaves `x` out, and `matrix.x == false` is true. A step that
is meant to run unless a leg says `false` has to compare the text: toJSON(matrix.x) != 'false'.
That mistake left the Test step of build.yml skipped for every leg that did not set `tests`.
"""

import re
import unittest
from pathlib import Path

WORKFLOWS = Path(__file__).resolve().parents[2] / ".github" / "workflows"

# A matrix value or an input compared with the literal `false`, either way round.
AGAINST_FALSE = re.compile(
    r"\b(?:matrix|inputs)\.[\w-]+\s*[!=]=\s*false\b|\bfalse\s*[!=]=\s*(?:matrix|inputs)\.[\w-]+"
)


def step_condition(workflow: str, step: str) -> str:
    """The `if:` of the step with this name."""
    lines = (WORKFLOWS / workflow).read_text(encoding="utf-8").splitlines()
    start = lines.index(f"      - name: {step}")
    for line in lines[start + 1 :]:
        if line.startswith("      - "):
            break
        if line.startswith("        if: "):
            return line.removeprefix("        if: ").strip()
    return ""


class WorkflowGuards(unittest.TestCase):
    def test_no_optional_value_is_compared_with_false(self) -> None:
        found = [
            f"{path.name}:{number}: {line.strip()}"
            for path in sorted(WORKFLOWS.glob("*.yml"))
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1)
            if not line.lstrip().startswith("#") and AGAINST_FALSE.search(line)
        ]
        self.assertEqual(found, [])

    def test_a_leg_runs_its_tests_unless_it_says_false(self) -> None:
        self.assertEqual(step_condition("build.yml", "Test"), "toJSON(matrix.tests) != 'false'")


if __name__ == "__main__":
    unittest.main()
