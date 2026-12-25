# SPDX-License-Identifier: GPL-3.0-or-later
"""Structural checks of the reusable docs-deploy-aws.yml: the account details are secrets, minimal
permissions, the OIDC roles, clean skips without secrets, and the rules that keep a preview inside
its own prefix."""
import os
import re
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TEXT = (ROOT / ".github/workflows/docs-deploy-aws.yml").read_text(encoding="utf-8")
SECRETS = ("DOCS_ROLE_ARN", "DOCS_PREVIEW_ROLE_ARN", "DOCS_BUCKET", "DOCS_DISTRIBUTION_ID")


def job(name: str) -> str:
    """The text of one top-level job."""
    match = re.search(rf"^  {re.escape(name)}:\n(.*?)(?=^  \S|\Z)", TEXT, re.S | re.M)
    assert match, name
    return match.group(1)


def steps(name: str) -> list[str]:
    """The steps of a job, each from its `name:` line."""
    return re.split(r"(?m)^      - name: ", job(name))[1:]


def script(job_name: str, step: str) -> str:
    """The shell script of one step."""
    body = next(s for s in steps(job_name) if s.startswith(step))
    return textwrap.dedent(body.split("run: |\n", 1)[1])


class DocsDeployAws(unittest.TestCase):
    def run_step(self, step: str, **env: str) -> tuple[subprocess.CompletedProcess, list[str]]:
        """Run a step of the deploy job with an `aws` that records its arguments."""
        with tempfile.TemporaryDirectory() as tmp:
            aws = Path(tmp, "aws")
            aws.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > "$AWS_LOG"\n', encoding="utf-8")
            aws.chmod(0o755)
            log = Path(tmp, "log")
            result = subprocess.run(
                ["bash", "-c", script("deploy", step)], capture_output=True, text=True, check=False,
                env={"PATH": f"{tmp}:{os.environ['PATH']}", "AWS_LOG": str(log), "GITHUB_ENV": f"{tmp}/env",
                     "GITHUB_OUTPUT": f"{tmp}/output", "PREVIEW": "false", "PR_NUMBER": "", "KEEP": "",
                     "CACHE_CONTROL": "", "BUCKET": "b", "REF": "r", "PRODUCTION_REF": "r", "HAVE_ROLE": "true",
                     "HAVE_BUCKET": "true", "HAVE_DISTRIBUTION": "true", **env})
            return result, log.read_text(encoding="utf-8").splitlines() if log.exists() else []

    def test_sync_leaves_the_kept_directories(self):
        plain = ["--no-cli-pager", "s3", "sync", "site/", "s3://b/forge/", "--delete", "--only-show-errors"]
        result, args = self.run_step("Sync to S3", PREFIX="forge")
        self.assertEqual((result.returncode, args), (0, plain), result.stderr)
        result, args = self.run_step(
            "Sync to S3", PREFIX="forge", KEEP="docs versions/v0.11.0-beta.1", CACHE_CONTROL="public, max-age=600")
        self.assertEqual(args, [*plain, "--cache-control", "public, max-age=600",
                                "--exclude", "docs/*", "--exclude", "versions/v0.11.0-beta.1/*"], result.stderr)

    def test_the_prefix_and_the_kept_paths_are_checked(self):
        for prefix, keep, good in (
            ("forge", "", True), ("forge/docs", "versions/v0.11.0-beta.1 api", True),
            ("forge/", "", False), ("/forge", "", False), ("forge/../adl", "", False), ("Forge", "", False),
            ("forge", "../adl", False), ("forge", "/docs", False), ("forge", "docs/", False), ("forge", "*", False),
        ):
            result, _ = self.run_step("Check the request", PREFIX=prefix, KEEP=keep)
            self.assertEqual(result.returncode == 0, good, (prefix, keep, result.stdout, result.stderr))

    def test_no_stored_keys(self):
        self.assertNotIn("aws-access-key-id", TEXT.lower())
        self.assertNotIn("AWS_SECRET", TEXT)

    def test_account_details_are_secrets_not_inputs_or_vars(self):
        declared = re.search(r"(?m)^    secrets:\n((?:      .*\n|        .*\n)+)", TEXT).group(1)
        for name in SECRETS:
            self.assertIn(f"      {name}:", declared)
            self.assertIn(f"secrets.{name}", TEXT)
        for old in ("inputs.role-arn", "inputs.distribution-id", "inputs.bucket", "vars.", "::add-mask::$"):
            self.assertNotIn(old, TEXT)

    def test_workflow_permissions_are_empty(self):
        self.assertRegex(TEXT, r"(?m)^permissions: \{\}$")

    def test_each_job_has_minimal_permissions(self):
        for name in ("deploy", "remove-preview"):
            perms = re.search(r"    permissions:\n((?:      .*\n)+)", job(name))
            self.assertIsNotNone(perms, name)
            granted = dict(line.strip().split(": ") for line in perms.group(1).splitlines())
            self.assertEqual(granted, {"contents": "read", "id-token": "write", "pull-requests": "write"}, name)

    def test_oidc_role_assumed_with_the_right_secret(self):
        deploy, remove = job("deploy"), job("remove-preview")
        self.assertIn("role-to-assume: ${{ secrets.DOCS_ROLE_ARN }}", deploy)
        self.assertIn("role-to-assume: ${{ secrets.DOCS_PREVIEW_ROLE_ARN }}", deploy)
        self.assertIn("role-to-assume: ${{ secrets.DOCS_PREVIEW_ROLE_ARN }}", remove)
        self.assertNotIn("DOCS_ROLE_ARN", remove.replace("DOCS_PREVIEW_ROLE_ARN", ""))
        self.assertRegex(deploy, r"Assume the production role\n        if: [^\n]*!inputs\.preview")
        self.assertRegex(deploy, r"Assume the preview role\n        if: [^\n]*&& inputs\.preview")

    def test_missing_secrets_and_forks_skip_every_later_step(self):
        for name in ("deploy", "remove-preview"):
            self.assertIn("skip=true", job(name))
            self.assertIn('"$HEAD_REPO" != "$REPO"', job(name))
            parts = steps(name)
            self.assertTrue(parts[0].startswith("Check the request"))
            for step in parts[1:]:
                header = step.split("\n        shell:")[0].split("\n        uses:")[0]
                self.assertIn("steps.check.outputs.skip != 'true'", header, step[:40])

    def test_a_skip_is_a_notice_or_warning_not_an_error(self):
        deploy = job("deploy")
        self.assertIn("::notice::No preview: a pull request from a fork", deploy)
        self.assertIn("::warning::Not deployed: secret(s) not available", deploy)
        self.assertIn("::warning::Preview not removed: secret(s) not available", job("remove-preview"))

    def test_inputs_and_secrets_never_expanded_in_run_scripts(self):
        for run in re.findall(r"run: \|\n((?:          .*\n|\n)+)", TEXT):
            self.assertNotIn("${{", run)

    def test_production_syncs_with_delete_to_the_prefix(self):
        self.assertIn('aws --no-cli-pager s3 sync site/ "s3://$BUCKET/$key/" --delete', TEXT)
        self.assertIn('key="$PREFIX"', TEXT)

    def test_preview_goes_under_the_preview_prefix(self):
        self.assertEqual(TEXT.count('key="_preview/$PREFIX/pr-$PR_NUMBER"'), 2)

    def test_production_only_from_the_production_ref(self):
        self.assertIn('"$REF" != "$PRODUCTION_REF"', job("deploy"))

    def test_both_jobs_invalidate_and_gate_on_mode(self):
        self.assertIn("if: inputs.mode == 'deploy'", job("deploy"))
        self.assertIn("if: inputs.mode == 'remove-preview'", job("remove-preview"))
        for name in ("deploy", "remove-preview"):
            self.assertIn("aws --no-cli-pager cloudfront create-invalidation", job(name))

    def test_every_uses_is_pinned_to_a_sha(self):
        uses = re.findall(r"uses: (\S+)@(\S+) # (v\S+)", TEXT)
        self.assertEqual(len(uses), TEXT.count("uses:"))
        for _, ref, _ in uses:
            self.assertRegex(ref, r"^[0-9a-f]{40}$")

    def test_aws_commands_page_nothing_and_no_echo_prints_a_value(self):
        for line in re.findall(r"^\s+aws .*$", TEXT, re.M):
            self.assertIn("--no-cli-pager", line)
        for line in TEXT.splitlines():
            if re.search(r"echo|body=", line):
                self.assertNotRegex(line, r"\$\{?(ROLE_ARN|BUCKET|DISTRIBUTION_ID)\b")
                self.assertNotIn("secrets.", line)


if __name__ == "__main__":
    unittest.main()
