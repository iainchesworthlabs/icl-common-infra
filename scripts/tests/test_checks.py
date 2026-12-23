# SPDX-License-Identifier: GPL-3.0-or-later
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_action_pinning as pin  # noqa: E402
import check_branch_name as branch  # noqa: E402
import check_changelog_fragment as frag  # noqa: E402
import check_text_policy as text  # noqa: E402

SHA = "a" * 40


class TextPolicy(unittest.TestCase):
    def test_clean_message(self):
        self.assertEqual(text.check_message("Fix the parser\n\nHandles empty input.", "m"), [])

    def test_signed_off_by_allowed(self):
        self.assertEqual(text.check_message("Fix\n\nBody.\n\nSigned-off-by: A B <a@b.c>", "m"), [])

    def test_coauthor_rejected(self):
        self.assertTrue(text.check_message("Fix\n\nBody.\n\nCo-Authored-By: X <x@y.z>", "m"))

    def test_dependabot_coauthor_is_allowed_in_a_commit_range_only(self):
        line = "Co-authored-by: dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>"
        message = f"Bump a\n\nBody.\n\nSigned-off-by: dependabot[bot] <support@github.com>\n{line}"
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self._commit_problems(tmp, message), [])
            other = message.replace("dependabot[bot] <49699333", "someone[bot] <49699333")
            self.assertTrue(self._commit_problems(tmp, other))
        self.assertTrue(text.check_message(message, "m"))

    def test_dependabot_squash_commit_may_quote_a_tool_name(self):
        line = "Co-authored-by: dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>"
        body = ("Bump a\n\nRelease notes: thanks to @Copilot for the fix.\n\n"
                "Signed-off-by: dependabot[bot] <support@github.com>")
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self._commit_problems(tmp, f"{body}\n{line}"), [])
        with tempfile.TemporaryDirectory() as tmp:
            self.assertTrue(self._commit_problems(tmp, body))

    @staticmethod
    def _commit_problems(tmp, message):
        import subprocess
        def git(*args):
            subprocess.run(["git", "-C", tmp, *args], check=True, capture_output=True)
        git("init", "-q")
        git("-c", "user.name=t", "-c", "user.email=t@t.t", "commit", "-q", "--allow-empty", "-m", "first")
        git("-c", "user.name=t", "-c", "user.email=t@t.t", "commit", "-q", "--allow-empty", "-m", message)
        out = subprocess.run([sys.executable, str(Path(text.__file__)), "commits", "HEAD~1..HEAD"], cwd=tmp,
                             capture_output=True, text=True)
        return [] if out.returncode == 0 else [out.stdout + out.stderr]

    @staticmethod
    def _pr_text(title, body, author):
        import subprocess
        with tempfile.TemporaryDirectory() as tmp:
            body_file = Path(tmp) / "body.txt"
            body_file.write_text(body, encoding="utf-8")
            out = subprocess.run([sys.executable, str(Path(text.__file__)), "text", "--title", title,
                                  "--body-file", str(body_file), "--pr-author", author],
                                 capture_output=True, text=True)
        return out.returncode, out.stdout + out.stderr

    def test_dependabot_body_may_quote_a_tool_name_in_release_notes(self):
        notes = "Bumps a from 1 to 2.\n\n- Fix by @brunoborges with @Copilot in a/b#1\n\nThe change is small."
        self.assertEqual(self._pr_text("Bump a from 1 to 2", notes, "dependabot[bot]")[0], 0)

    def test_the_relaxation_is_for_dependabot_and_the_body_only(self):
        notes = "Bumps a.\n\n- Fix with @Copilot in a/b#1\n\nThe change is small."
        # Any other author, and a branch that is merely called dependabot/..., is checked as before.
        for author in ("", "someone", "dependabot", "app/dependabot", "dependabot[bot]x"):
            self.assertEqual(self._pr_text("Bump a", notes, author)[0], 1, author)
        # The title is not relaxed.
        self.assertEqual(self._pr_text("Bump a with Copilot", "Bumps a.", "dependabot[bot]")[0], 1)

    def test_dependabot_body_is_still_checked_for_attribution_and_trailers(self):
        for body in ("Bumps a.\n\nGenerated with Copilot",
                     "Bumps a.\n\nCo-authored-by: Copilot <c@c.c>",
                     "Bumps a.\n\nReviewed-by: X <x@y.z>",
                     "Bumps a. \U0001F916"):
            code, output = self._pr_text("Bump a", body, "dependabot[bot]")
            self.assertEqual(code, 1, body)

    def test_html_comments_in_a_pr_body_are_not_checked(self):
        marker = '<!-- tool-attribution: {"app":"claude"} -->'
        self.assertEqual(self._pr_text("Fix a", f"{marker}\nFixes a.\n\nMore text.", "")[0], 0)
        multiline = "Fixes a.\n\n<!--\nGenerated with Copilot\nCo-authored-by: X <x@y.z>\n-->\n\nMore text."
        self.assertEqual(self._pr_text("Fix a", multiline, "")[0], 0)

    def test_text_outside_html_comments_is_still_checked(self):
        for body in ("<!-- marker -->\nFixed with Claude.",
                     "Fixes a. <!-- marker --> Generated with a tool.",
                     "<!-- never closed\nFixed with Claude.",
                     "Fixes a.\n\n<!-- marker -->\nReviewed-by: X <x@y.z>"):
            self.assertEqual(self._pr_text("Fix a", body, "")[0], 1, body)
        # The title is not stripped.
        self.assertEqual(self._pr_text("Fix a <!-- claude -->", "Fixes a.", "")[0], 1)

    def test_strip_html_comments_keeps_line_breaks(self):
        self.assertEqual(text.strip_html_comments("a\n<!-- x\ny -->\nb"), "a\n\n\nb")

    def test_changelog_footer_allowed(self):
        self.assertEqual(text.check_message("Fix\n\nBody.\n\nChangelog: changelog.d/a.fixed.md", "m"), [])
        self.assertEqual(text.check_message("Fix\n\nBody.\n\nchangelog: changelog.d/a.fixed.md", "m"), [])
        self.assertEqual(
            text.check_message("Fix\n\nBody.\n\nChangelog: changelog.d/a.fixed.md\nSigned-off-by: A B <a@b.c>", "m"), [])

    def test_changelog_footer_allowed_in_a_pull_request_body(self):
        self.assertEqual(self._pr_text("Fix a", "Fixes a.\n\nChangelog: changelog.d/a.fixed.md.", "")[0], 0)

    def test_changelog_footer_does_not_let_other_trailers_through(self):
        problems = text.check_message("Fix\n\nBody.\n\nChangelog: changelog.d/a.fixed.md\nReviewed-by: X <x@y.z>", "m")
        self.assertEqual(len(problems), 1)
        self.assertIn("'Reviewed-by' is not allowed", problems[0])

    def test_checks_footer_allowed(self):
        for footer in ("Checks: `a.py` passes.", "checks: all pass", "Checks: all pass\nSigned-off-by: A B <a@b.c>"):
            self.assertEqual(text.check_message(f"Fix\n\nBody.\n\n{footer}", "m"), [], footer)
            self.assertEqual(self._pr_text("Fix a", f"Fixes a.\n\n{footer}", "")[0], 0, footer)

    def test_checks_footer_does_not_let_other_lines_through(self):
        problems = text.check_message("Fix\n\nBody.\n\nChecks: all pass\nReviewed-by: X <x@y.z>", "m")
        self.assertEqual(len(problems), 1)
        self.assertIn("'Reviewed-by' is not allowed", problems[0])
        # Only the exact word is accepted, and the text after it is still checked.
        self.assertTrue(text.check_message("Fix\n\nBody.\n\nCheck: all pass", "m"))
        self.assertTrue(text.check_message("Fix\n\nBody.\n\nChecks: run by Claude", "m"))

    def test_other_trailer_rejected(self):
        problems = text.check_message("Fix\n\nBody.\n\nReviewed-by: X <x@y.z>", "m")
        self.assertTrue(any("not allowed" in p for p in problems))

    def test_key_value_line_outside_the_last_paragraph_is_allowed(self):
        self.assertEqual(text.check_message("Fix\n\nBody.\n\nChecked: all legs\n\nMore text.", "m"), [])
        self.assertEqual(text.check_message("Fix\n\nChecked: all legs\nThen a sentence.", "m"), [])

    def test_trailer_message_says_how_to_fix_it(self):
        problems = text.check_message("Fix\n\nBody.\n\nChecked: all legs", "m")
        self.assertTrue(any("closing sentence" in p for p in problems))

    def test_generated_line_and_tool_names(self):
        self.assertTrue(text.check_message("Fix\n\nGenerated with a tool", "m"))
        self.assertTrue(text.check_message("Fix with Claude", "m"))
        self.assertTrue(text.check_message("Fix\n\n\U0001F916 done", "m"))

    def test_file_text_allows_ordinary_generated_comments(self):
        self.assertEqual(text.check_file_text("# C4702 fires in code generated by qmlcachegen.\n"), [])
        self.assertEqual(text.check_file_text("// generated with cmake configure_file\n"), [])

    def test_file_text_flags_generated_by_a_tool(self):
        self.assertEqual([n for n, _ in text.check_file_text("ok\nGenerated with Claude Code\n")], [2])

    def test_word_boundaries(self):
        self.assertEqual(text.check_message("Fix the codex of rules", "m") != [], True)  # 'codex' is a listed name
        self.assertEqual(text.check_message("Adjust Geminid spacing", "m"), [])


class Pinning(unittest.TestCase):
    def scan(self, body):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "w.yml"
            p.write_text(body)
            return pin.scan(p)

    def test_pinned_passes(self):
        problems, warnings = self.scan(f"steps:\n  - uses: actions/checkout@{SHA} # v7.0.1\n")
        self.assertEqual((problems, warnings), ([], []))

    def test_tag_fails(self):
        problems, _ = self.scan("steps:\n  - uses: actions/checkout@v4\n")
        self.assertEqual(len(problems), 1)

    def test_local_and_docker(self):
        self.assertEqual(self.scan("steps:\n  - uses: ./.github/actions/x\n")[0], [])
        self.assertEqual(self.scan("steps:\n  - uses: $/actions/x\n")[0], [])
        self.assertEqual(len(self.scan("steps:\n  - uses: docker://alpine:3\n")[0]), 1)

    def test_missing_comment_warns(self):
        problems, warnings = self.scan(f"steps:\n  - uses: a/b@{SHA}\n")
        self.assertEqual((problems, len(warnings)), ([], 1))

    def test_reusable_workflow_call(self):
        problems, _ = self.scan("jobs:\n  x:\n    uses: o/r/.github/workflows/w.yml@main\n")
        self.assertEqual(len(problems), 1)


class Branch(unittest.TestCase):
    def test_names(self):
        for good in ("develop", "main", "feature/a-b", "agent/fix-parser/part-2", "release/1.2",
                     "dependabot/npm/x", "gh-readonly-queue/develop/pr-1", "quality-history", "gh-pages"):
            self.assertTrue(branch.ok(good), good)
        for bad in ("Feature/A", "fix/x", "feature/", "feature/a_b", "release/1", "wip", "quality-history/x"):
            self.assertFalse(branch.ok(bad), bad)

    def test_project_prefixes(self):
        self.assertFalse(branch.ok("spike/gpu-probe"))
        self.assertTrue(branch.ok("spike/gpu-probe", ["spike"]))
        self.assertTrue(branch.ok("feature/a-b", ["spike"]))
        self.assertFalse(branch.ok("Spike/x", ["spike"]))
        self.assertFalse(branch.ok("spike/", ["spike"]))
        self.assertFalse(branch.ok("spikes/x", ["spike"]))

    def test_prefix_file(self):
        self.assertEqual(branch.read_prefixes("# a note\nspike\n\nquality-run  # trailing\nspike\n"),
                         ["spike", "quality-run"])
        for bad in ("Spike", "feature", "dependabot", "two words", "a/b", "-x"):
            with self.assertRaises(ValueError, msg=bad):
                branch.read_prefixes(bad + "\n")


class Fragment(unittest.TestCase):
    GOOD = "**Parser accepts empty input.** It returns an empty list."

    def test_valid(self):
        self.assertEqual(frag.check({"changelog.d/empty-input.fixed.md": self.GOOD}, ["src/a.cpp"], False), [])

    def test_missing_for_source_change(self):
        self.assertEqual(len(frag.check({}, ["src/a.cpp"], False)), 1)

    def test_label_waives(self):
        self.assertEqual(frag.check({}, ["src/a.cpp"], True), [])

    def test_docs_only_needs_none(self):
        self.assertEqual(frag.check({}, ["docs/a.md", ".github/workflows/x.yml"], False), [])

    def test_docs_site_configuration_needs_none(self):
        self.assertEqual(frag.check({}, ["docs/a.md", "mkdocs.yml", "requirements/docs.txt"], False), [])

    def test_bad_name_and_shape(self):
        self.assertTrue(frag.check({"changelog.d/x.md": self.GOOD}, [], False))
        self.assertTrue(frag.check({"changelog.d/x.fixed.md": "no bold"}, [], False))
        self.assertTrue(frag.check({"changelog.d/x.fixed.md": "**a**\n\nb"}, [], False))

    def test_changelog_edit_rejected(self):
        self.assertTrue(frag.check({}, ["CHANGELOG.md"], False))
        self.assertTrue(frag.check({}, ["src/a.cpp", "CHANGELOG.md"], False))

    def test_changelog_edit_allowed_for_release_assembly(self):
        self.assertEqual(frag.check({}, ["CHANGELOG.md", "CMakeLists.txt", "changelog.d/a.fixed.md"], True), [])


if __name__ == "__main__":
    unittest.main()
