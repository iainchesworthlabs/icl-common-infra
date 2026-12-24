#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Remove the attribution lines that Claude Code adds to pull requests, issues, comments and reviews.

    strip_pr_footer.py --repo OWNER/NAME --number N    # edit the pull request, with gh and GH_TOKEN
    strip_pr_footer.py --event                         # edit what the GitHub Actions event is about
    strip_pr_footer.py --stdin                         # clean stdin to stdout

Claude Code on the web adds a footer each time it saves a text, whatever the repository's settings
say. A line is removed only when the whole line is one of these:

  - the footer that names Claude Code, and the "---" rule above it
  - a bare link to a claude.ai/code session, with or without its "Claude-Session:" key
  - the "Requested by" line that links to a claude.ai project thread
  - the hidden claude-projects-attribution comment
  - a co-author trailer with the address of the tool

The same words inside a sentence or a fenced code block stay. A body with none of these lines is
left byte for byte as it was, and no request to change it is sent.

GitHub refuses an empty comment, so a comment that holds nothing else is deleted, and a review that
holds nothing else gets a short note.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

# "[ ]" and "[:]" keep check_text_policy.py from reading these patterns as attribution lines.
ATTRIBUTION = [
    re.compile(r"[_*]*(?:\U0001F916\s*)?(?:Generated|Addressed|Created|Written|Posted)[ ](?:by|with) "
               r"(?:\[Claude Code\]\(https://(?:claude\.ai|claude\.com)/[^)\s]*\)|Claude Code)[_*]*"),
    re.compile(r"(?:Claude-Session:\s*)?https://claude\.ai/code/session_[\w-]+"),
    re.compile(r"_Requested by .*\]\(https://claude\.ai/code/[^)\s]*\)_"),
    re.compile(r"<!-- claude-projects-attribution: .*-->"),
    re.compile(r"Co-authored-by[:].*<noreply@anthropic\.com>", re.IGNORECASE),
]
FENCE = re.compile(r" {0,3}(`{3,}|~{3,})(.*)")


def strip_attribution(body: str) -> str:
    """The text without the attribution lines, or the same string when it has none."""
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


def target(event_name: str, event: dict, repo: str) -> tuple[str, str, str]:
    """What the event is about: the API path of its text, the method that changes it, and what to do when
    nothing is left (empty, delete or note)."""
    if event_name == "pull_request":
        return f"repos/{repo}/pulls/{event['pull_request']['number']}", "PATCH", "empty"
    if event_name == "issues":
        return f"repos/{repo}/issues/{event['issue']['number']}", "PATCH", "empty"
    if event_name == "issue_comment":
        return f"repos/{repo}/issues/comments/{event['comment']['id']}", "PATCH", "delete"
    if event_name == "pull_request_review_comment":
        return f"repos/{repo}/pulls/comments/{event['comment']['id']}", "PATCH", "delete"
    if event_name == "pull_request_review":
        return f"repos/{repo}/pulls/{event['pull_request']['number']}/reviews/{event['review']['id']}", "PUT", "note"
    raise ValueError(f"no text to clean for the event '{event_name}'")


def clean(path: str, method: str = "PATCH", when_empty: str = "empty") -> None:
    # The text is read here, not from the event: it may have been edited since the run was queued.
    body = json.loads(gh(path))["body"] or ""
    text = strip_attribution(body)
    if text == body:
        print(f"no attribution lines in {path}")
        return
    if not text and when_empty == "delete":
        gh("--method", "DELETE", path)
        print(f"deleted {path}: it held only attribution lines")
        return
    if not text and when_empty == "note":
        text = "Footer removed."
    gh("--method", method, path, "--input", "-", stdin=json.dumps({"body": text}))
    print(f"removed the attribution lines from {path}")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--stdin", action="store_true")
    ap.add_argument("--event", action="store_true")
    ap.add_argument("--repo")
    ap.add_argument("--number", type=int)
    args = ap.parse_args(argv)
    if args.stdin:
        sys.stdout.write(strip_attribution(sys.stdin.read()))
        return 0
    if args.event:
        event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
        clean(*target(os.environ["GITHUB_EVENT_NAME"], event, os.environ["GITHUB_REPOSITORY"]))
        return 0
    if not args.repo or not args.number:
        ap.error("give --stdin, --event, or --repo and --number")
    clean(f"repos/{args.repo}/pulls/{args.number}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
