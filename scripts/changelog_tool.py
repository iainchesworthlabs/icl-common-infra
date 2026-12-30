#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Assemble changelog fragments and extract release notes.

    changelog_tool.py assemble --version 1.4.0 --date 2026-10-22 [--root .]
        Move every changelog.d/<slug>.<type>.md into a new "## [1.4.0] - 2026-10-22"
        section of CHANGELOG.md (above the previous release), grouped under
        ### Added / Changed / Deprecated / Removed / Fixed / Security, then delete the
        fragments. changelog.d/README.md stays. Exit 1 when there are no fragments.

    changelog_tool.py notes --version 1.4.0 [--allow-pending] [--link-base URL] [--root .]
        Print the body of that version's section of CHANGELOG.md. With --allow-pending, when
        there is no such section, print the notes the pending fragments in changelog.d would
        make, without changing any file (for a release candidate, whose fragments are
        assembled only for the final release). Exit 1 when neither exists. With --link-base,
        every relative link target is made absolute by putting URL in front of it (a release
        page cannot resolve a path in the repository); links with a scheme, a leading # or a
        leading / are left alone. A paragraph or list item that is wrapped over several lines
        is printed as one line, because a release page shows every line break of its source.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ORDER = ["added", "changed", "deprecated", "removed", "fixed", "security"]
NAME = re.compile(r"^(?P<slug>.+)\.(?P<type>added|changed|deprecated|removed|fixed|security)\.md$")
HEADER = "# Changelog\n\nAll notable changes are listed here. Each release section is assembled from the\nfragments in `changelog.d/`.\n\n"


def collect(root: Path):
    groups = {t: [] for t in ORDER}
    files = []
    for path in sorted((root / "changelog.d").glob("*.md")):
        m = NAME.match(path.name)
        if not m:
            continue
        groups[m.group("type")].append(path.read_text(encoding="utf-8").strip())
        files.append(path)
    return groups, files


def render_groups(groups: dict) -> list[str]:
    out = []
    for t in ORDER:
        if groups[t]:
            out.append(f"### {t.capitalize()}\n")
            out.extend(f"- {item}\n" for item in groups[t])
    return out


def render_section(version: str, date: str, groups: dict) -> str:
    return "\n".join([f"## [{version}] - {date}\n"] + render_groups(groups)) + "\n"


def assemble(root: Path, version: str, date: str) -> int:
    groups, files = collect(root)
    if not files:
        print("no changelog fragments", file=sys.stderr)
        return 1
    changelog = root / "CHANGELOG.md"
    existing = changelog.read_text(encoding="utf-8") if changelog.exists() else HEADER
    if f"## [{version}]" in existing:
        print(f"CHANGELOG.md already has {version}", file=sys.stderr)
        return 1
    section = render_section(version, date, groups)
    m = re.search(r"^## \[", existing, re.MULTILINE)
    new = existing[: m.start()] + section + existing[m.start():] if m else existing.rstrip("\n") + "\n\n" + section
    changelog.write_text(new, encoding="utf-8")
    for f in files:
        f.unlink()
    print(f"assembled {len(files)} fragment(s) into {version}")
    return 0


LINK = re.compile(r"(\]\()(?P<target>[^)\s]+)(?P<rest>[^)]*\))")
ABSOLUTE = re.compile(r"^([A-Za-z][A-Za-z0-9+.-]*:|#|/)")


def absolute_links(text: str, link_base: str) -> str:
    """Put link_base in front of every relative inline link target."""
    if not link_base:
        return text

    def fix(m):
        target = m.group("target")
        if ABSOLUTE.match(target):
            return m.group(0)
        if target.startswith("./"):
            target = target[2:]
        return f"{m.group(1)}{link_base}{target}{m.group('rest')}"

    return LINK.sub(fix, text)


FENCE = re.compile(r"^\s*(?P<mark>`{3,}|~{3,})")
ITEM = re.compile(r"^(?P<lead>\s*(?:[-*+]|\d{1,9}[.)])\s+)\S")
# A line that starts a block of its own, so it is never the rest of the line before it.
BLOCK = re.compile(r"^\s*(?:#{1,6}\s|>|\||<|(?:[-*+]|\d{1,9}[.)])(?:\s|$)|\[[^\]]+\]:\s|(?:=+|-+|\*{3,}|_{3,})\s*$)")
# A line that the next one never continues: a heading, a quote, a table row, HTML or a link definition.
CLOSED = re.compile(r"^\s*(?:#{1,6}\s|>|\||<|\[[^\]]+\]:\s|(?:\*{3,}|_{3,}|-{3,})\s*$)")


def unwrap(text: str) -> str:
    """Join the lines of each wrapped paragraph and list item.

    A Markdown file shows a single line break as a space, but a GitHub release page (like an issue or
    a comment) shows it as a line break. Fenced and indented code, tables, quotes, HTML and hard
    breaks (two spaces or a backslash at the end of a line) are left as they are.
    """
    out: list[str] = []
    fence = ""
    open_line = False  # whether the next line can continue the last one
    content = 0  # the column where the text of the current list item starts, 0 outside a list
    for line in text.split("\n"):
        mark = FENCE.match(line)
        if fence:
            if mark and mark["mark"].startswith(fence) and line.strip() == mark["mark"]:
                fence = ""
            out.append(line)
            continue
        if mark:
            fence, open_line = mark["mark"], False
            out.append(line)
            continue
        if not line.strip():
            open_line = False
            out.append(line)
            continue
        if open_line and not BLOCK.match(line):
            out[-1] = f"{out[-1]} {line.strip()}"
        else:
            indent = len(line) - len(line.lstrip())
            item = ITEM.match(line)
            code = not open_line and indent >= content + 4
            if code:
                out.append(line)
                continue
            if item:
                content = len(item["lead"])
            elif indent == 0:
                content = 0
            out.append(line)
        open_line = not CLOSED.match(line)
        if line.endswith(("  ", "\\")):
            out[-1] = out[-1].rstrip() + line[len(line.rstrip()):]
            open_line = False
    return "\n".join(out)


def notes(root: Path, version: str, allow_pending: bool = False, link_base: str = "") -> int:
    text = (root / "CHANGELOG.md").read_text(encoding="utf-8") if (root / "CHANGELOG.md").exists() else ""
    m = re.search(rf"^## \[{re.escape(version)}\][^\n]*\n(?P<body>.*?)(?=^## \[|\Z)", text, re.MULTILINE | re.DOTALL)
    if m:
        print(absolute_links(unwrap(m.group("body").strip()), link_base))
        return 0
    if allow_pending:
        groups, files = collect(root)
        if files:
            print(absolute_links(unwrap("\n".join(render_groups(groups)).strip()), link_base))
            return 0
    print(f"no section for {version} in CHANGELOG.md" + (" and no pending fragments" if allow_pending else ""),
          file=sys.stderr)
    return 1


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("assemble")
    a.add_argument("--version", required=True)
    a.add_argument("--date", required=True)
    a.add_argument("--root", default=".")
    n = sub.add_parser("notes")
    n.add_argument("--version", required=True)
    n.add_argument("--allow-pending", action="store_true")
    n.add_argument("--link-base", default="")
    n.add_argument("--root", default=".")
    args = ap.parse_args(argv)
    root = Path(args.root)
    if args.cmd == "assemble":
        return assemble(root, args.version, args.date)
    return notes(root, args.version, args.allow_pending, args.link_base)


if __name__ == "__main__":
    sys.exit(main())
