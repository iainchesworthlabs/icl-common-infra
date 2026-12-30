# SPDX-License-Identifier: GPL-3.0-or-later
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import changelog_tool as t  # noqa: E402


class Tool(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.TemporaryDirectory()
        self.root = Path(self.d.name)
        (self.root / "changelog.d").mkdir()
        (self.root / "changelog.d/README.md").write_text("readme")
        (self.root / "changelog.d/a.fixed.md").write_text("**Fix A.** Details.\n")
        (self.root / "changelog.d/b.added.md").write_text("**Add B.** Details.\n")

    def tearDown(self):
        self.d.cleanup()

    def test_assemble_groups_and_deletes(self):
        self.assertEqual(t.assemble(self.root, "1.0.0", "2026-10-22"), 0)
        text = (self.root / "CHANGELOG.md").read_text()
        self.assertLess(text.index("### Added"), text.index("### Fixed"))
        self.assertIn("- **Add B.** Details.", text)
        self.assertFalse((self.root / "changelog.d/a.fixed.md").exists())
        self.assertTrue((self.root / "changelog.d/README.md").exists())

    def test_second_release_goes_above_first(self):
        t.assemble(self.root, "1.0.0", "2026-10-22")
        (self.root / "changelog.d/c.changed.md").write_text("**Change C.** Details.\n")
        t.assemble(self.root, "1.1.0", "2026-11-01")
        text = (self.root / "CHANGELOG.md").read_text()
        self.assertLess(text.index("[1.1.0]"), text.index("[1.0.0]"))

    def test_duplicate_version_and_no_fragments_fail(self):
        t.assemble(self.root, "1.0.0", "2026-10-22")
        self.assertEqual(t.assemble(self.root, "1.0.0", "2026-10-22"), 1)

    def test_notes(self):
        t.assemble(self.root, "1.0.0", "2026-10-22")
        self.assertEqual(t.notes(self.root, "1.0.0"), 0)
        self.assertEqual(t.notes(self.root, "9.9.9"), 1)

    def capture(self, **kwargs):
        import contextlib
        import io

        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            status = t.notes(self.root, "1.0.0", **kwargs)
        return status, out.getvalue()

    def test_link_base_makes_relative_links_absolute(self):
        base = "https://github.com/o/r/blob/v1.0.0/"
        text = ("See [a](docs/a.md), [b](./docs/b.md#x), [c](https://example.org/c), [d](#top), [e](/abs) "
                "and [f](docs/f.md \"title\").")
        out = t.absolute_links(text, base)
        self.assertIn(f"[a]({base}docs/a.md)", out)
        self.assertIn(f"[b]({base}docs/b.md#x)", out)
        self.assertIn(f'[f]({base}docs/f.md "title")', out)
        for kept in ("(https://example.org/c)", "(#top)", "(/abs)"):
            self.assertIn(kept, out)
        self.assertEqual(t.absolute_links(text, ""), text)

    def test_notes_apply_the_link_base(self):
        (self.root / "changelog.d" / "c.changed.md").write_text("**Changed C.** See [x](docs/x.md).\n", encoding="utf-8")
        status, text = self.capture(allow_pending=True, link_base="https://h/blob/v1/")
        self.assertEqual(status, 0)
        self.assertIn("[x](https://h/blob/v1/docs/x.md)", text)

    def test_unwrap_joins_wrapped_text(self):
        text = "One\ntwo\nthree.\n\n- **Item.** First\n  second.\n- Next\n  line.\n  - Nested\n    more.\n\n  Second paragraph\n  of it."
        self.assertEqual(t.unwrap(text), "One two three.\n\n- **Item.** First second.\n- Next line.\n  - Nested more.\n\n"
                                         "  Second paragraph of it.")

    def test_unwrap_leaves_other_blocks_alone(self):
        for text in ("```sh\na\nb\n```\n\nText.", "~~~\n- a\nb\n~~~", "- Item:\n\n  ```sh\n  a\n  b\n  ```",
                     "| a | b |\n| --- | --- |\n| 1 | 2 |", "> one\n> two", "### Title\nText.", "Para.\n\n    code\n    more",
                     "- Item.\n\n      code\n      more", "One  \ntwo", "One\\\ntwo", "1. a\n2. b", "[a]: https://a\n[b]: https://b",
                     "Title\n===", "<details>\n<summary>x</summary>"):
            with self.subTest(text=text):
                self.assertEqual(t.unwrap(text), text)

    def test_notes_are_unwrapped_and_the_changelog_is_not(self):
        (self.root / "changelog.d" / "c.changed.md").write_text("**Changed C.** One\n  two.\n", encoding="utf-8")
        self.assertIn("- **Changed C.** One two.\n", self.capture(allow_pending=True)[1])
        t.assemble(self.root, "1.0.0", "2026-10-22")
        self.assertIn("One\n  two.", (self.root / "CHANGELOG.md").read_text(encoding="utf-8"))
        self.assertIn("- **Changed C.** One two.\n", self.capture()[1])

    def test_pending_notes_come_from_fragments_and_change_nothing(self):
        self.assertEqual(self.capture()[0], 1)
        status, text = self.capture(allow_pending=True)
        self.assertEqual(status, 0)
        self.assertLess(text.index("### Added"), text.index("### Fixed"))
        self.assertIn("- **Add B.** Details.", text)
        self.assertNotIn("## [", text)
        self.assertTrue((self.root / "changelog.d/a.fixed.md").exists())
        self.assertFalse((self.root / "CHANGELOG.md").exists())

    def test_assembled_section_wins_over_pending(self):
        t.assemble(self.root, "1.0.0", "2026-10-22")
        (self.root / "changelog.d/c.changed.md").write_text("**Change C.** Details.\n")
        status, text = self.capture(allow_pending=True)
        self.assertEqual(status, 0)
        self.assertNotIn("Change C", text)

    def test_pending_with_no_fragments_fails(self):
        for f in (self.root / "changelog.d").glob("*.*.md"):
            f.unlink()
        self.assertEqual(self.capture(allow_pending=True)[0], 1)


if __name__ == "__main__":
    unittest.main()
