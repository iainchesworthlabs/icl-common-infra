#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Prints the body of a pull request as it is now.
#
#   PR_BODY=<body from the event> current_pr_body.sh <owner/repo> <number>
#
# The event that started a run holds the body as it was then, and a re-run gets the same event. When the body cannot
# be read (no gh, no number, an API error, or a token without `pull-requests: read` on a private repository), this
# prints $PR_BODY with a warning, so the check is never skipped. The exit status is always 0.
set -uo pipefail

repo="${1:-}"
number="${2:-}"

if [ -n "$repo" ] && [ -n "$number" ] \
    && body="$(gh api "repos/$repo/pulls/$number" --jq '.body // ""')"; then
    printf '%s' "$body"
    exit 0
fi

echo "::warning title=Policy checks::Could not read the current pull request body. Checking the one from the event." >&2
printf '%s' "${PR_BODY:-}"
