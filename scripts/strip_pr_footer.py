#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Remove the attribution lines that Claude Code adds to a pull request body.

    strip_pr_footer.py --repo OWNER/NAME --number N    # edit the pull request, with gh and GH_TOKEN
    strip_pr_footer.py --stdin                         # clean stdin to stdout

Claude Code on the web adds a footer each time it saves a body, whatever the repository's settings
say. A line is removed only when the whole line is one of these:

  - the footer that links to Claude Code, and the "---" rule above it
  - a bare link to a claude.ai/code session
  - the "Requested by" line that links to a claude.ai project thread
  - the hidden claude-projects-attribution comment

The same words inside a sentence or a fenced code block stay. A body with none of these lines is
left byte for byte as it was, and no request to change it is sent.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys

# "[ ]by" and "[ ]with" keep check_text_policy.py from reading these patterns as attribution lines.
ATTRIBUTION = [
    re.compile(r"_?(?:\U0001F916\s*)?Generated[ ](?:by|with) \[Claude Code\]\(https://(?:claude\.ai|claude\.com)/[^)\s]*\)_?"),
    re.compile(r"https://claude\.ai/code/session_\w+"),
    re.compile(r"_Requested by .*\]\(https://claude\.ai/code/[^)\s]*\)_"),
    re.compile(r"<!-- claude-projects-attribution: .*-->"),
]
FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")


def strip_attribution(body: str) -> str:
    """The body without the attribution lines, or the same string when it has none."""
    kept: list[str] = []
    fence = ""
    removed = False
    for line in body.splitlines(keepends=True):
        mark = FENCE.match(line.rstrip("\r\n"))
        if fence:
            if mark and mark.group(1).startswith(fence) and not mark.group(2).strip():
                fence = ""
        elif mark:
            fence = mark.group(1)
        elif any(p.fullmatch(line.strip()) for p in ATTRIBUTION):
            removed = True
            drop_rule(kept)
            continue
        kept.append(line)
    return "".join(kept).strip() if removed else body


def drop_rule(kept: list[str]) -> None:
    """Drop a trailing "---" and the blank lines after it. Under a line of text, "---" makes a heading, so it stays."""
    end = len(kept)
    while end and not kept[end - 1].strip():
        end -= 1
    if end and kept[end - 1].strip() == "---" and (end == 1 or not kept[end - 2].strip()):
        del kept[end - 1:]


def gh(*args: str, stdin: str | None = None) -> str:
    return subprocess.run(["gh", "api", *args], input=stdin, stdout=subprocess.PIPE, text=True, check=True).stdout


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--stdin", action="store_true")
    ap.add_argument("--repo")
    ap.add_argument("--number", type=int)
    args = ap.parse_args(argv)
    if args.stdin:
        sys.stdout.write(strip_attribution(sys.stdin.read()))
        return 0
    if not args.repo or not args.number:
        ap.error("give --stdin, or --repo and --number")

    # The body is read here, not from the event: it may have been edited since the run was queued.
    path = f"repos/{args.repo}/pulls/{args.number}"
    body = json.loads(gh(path))["body"] or ""
    clean = strip_attribution(body)
    if clean == body:
        print("no attribution lines in the pull request body")
        return 0
    gh("--method", "PATCH", path, "--input", "-", stdin=json.dumps({"body": clean}))
    print("removed the attribution lines from the pull request body")
    return 0


if __name__ == "__main__":
    sys.exit(main())
