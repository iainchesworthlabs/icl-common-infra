# SPDX-License-Identifier: GPL-3.0-or-later
import json
import os
import shutil
import sys
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "prune_actions_cache.sh"
def find_bash():
    """bash, and on Windows Git's: the bash.exe on PATH there may be the WSL launcher."""
    if sys.platform == "win32":
        for base in (os.environ.get("ProgramFiles", ""), os.environ.get("ProgramFiles(x86)", "")):
            candidate = Path(base) / "Git" / "bin" / "bash.exe"
            if base and candidate.is_file():
                return str(candidate)
        return None
    return shutil.which("bash")


BASH = find_bash()
HEX16 = "0123456789abcdef"
HEX64 = "0123456789abcdef" * 4


def cache(cache_id, key, ref, created, accessed=None, size=1048576, version="v1"):
    return {
        "id": cache_id,
        "key": key,
        "ref": ref,
        "version": version,
        "sizeInBytes": size,
        "createdAt": created,
        "lastAccessedAt": accessed or created,
    }


@unittest.skipUnless(BASH and shutil.which("jq"), "needs bash and jq")
class Plan(unittest.TestCase):
    def run_plan(self, caches, refs, *extra):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        caches_file = Path(tmp.name) / "caches.json"
        refs_file = Path(tmp.name) / "refs.txt"
        caches_file.write_text(json.dumps(caches), encoding="utf-8")
        refs_file.write_text("\n".join(refs) + "\n", encoding="utf-8")
        done = subprocess.run(
            [
                BASH,
                SCRIPT.as_posix(),
                "--dry-run",
                "--repo",
                "o/r",
                "--caches-file",
                caches_file.as_posix(),
                "--refs-file",
                refs_file.as_posix(),
                *extra,
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        return done

    @staticmethod
    def dropped(output):
        """The (reason, id-bearing key prefix) rows of the plan table."""
        rows = []
        for line in output.splitlines():
            if line.startswith("| ") and line.split("|")[1].strip() in ("ref gone", "superseded", "purged"):
                cells = [c.strip() for c in line.strip("|").split("|")]
                rows.append((cells[0], cells[2].strip("`"), cells[3].strip("`")))
        return rows

    def test_entry_of_a_deleted_branch_goes_and_a_live_one_stays(self):
        key = f"vcpkg-binary-cache-x64-linux-{HEX16}"
        done = self.run_plan(
            [
                cache(1, key, "refs/heads/gone", "2026-10-01T00:00:00Z"),
                cache(2, key, "refs/heads/develop", "2026-10-01T00:00:00Z"),
            ],
            ["refs/heads/develop"],
        )
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual([(r[0], r[1]) for r in self.dropped(done.stdout)], [("ref gone", "refs/heads/gone")])
        self.assertIn("dry run: nothing deleted.", done.stdout)

    def test_older_generation_of_a_family_is_superseded(self):
        done = self.run_plan(
            [
                cache(1, f"vcpkg-binary-cache-x64-linux-{HEX16}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
                cache(2, "vcpkg-binary-cache-x64-linux-fedcba9876543210", "refs/heads/develop", "2026-10-02T00:00:00Z"),
                cache(3, f"vcpkg-binary-cache-x64-windows-{HEX16}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
            ],
            ["refs/heads/develop"],
            "--grace-minutes",
            "0",
        )
        self.assertEqual(done.returncode, 0, done.stderr)
        rows = self.dropped(done.stdout)
        self.assertEqual([(r[0], r[2]) for r in rows], [("superseded", f"vcpkg-binary-cache-x64-linux-{HEX16}")])

    def test_older_vcpkg_tool_release_is_superseded_per_os(self):
        done = self.run_plan(
            [
                cache(1, f"vcpkg-tool-Linux-X64-2026-06-01-{HEX16}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
                cache(2, "vcpkg-tool-Linux-X64-2026-09-26-fedcba9876543210", "refs/heads/develop", "2026-10-02T00:00:00Z"),
                cache(3, f"vcpkg-tool-macOS-ARM64-2026-06-01-{HEX16}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
                cache(4, f"vcpkg-tool-LinuxSelfHosted-X64-2026-06-01-{HEX16}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
            ],
            ["refs/heads/develop"],
            "--grace-minutes",
            "0",
        )
        self.assertEqual(done.returncode, 0, done.stderr)
        rows = self.dropped(done.stdout)
        self.assertEqual([(r[0], r[2]) for r in rows], [("superseded", f"vcpkg-tool-Linux-X64-2026-06-01-{HEX16}")])

    def test_vcpkg_generations_are_one_family_with_and_without_a_lineage(self):
        # vcpkg[-downloads]-<OS>-<ARCH>-<40 hex>-<64 hex>[-<lineage>][-<16 hex>]: the optional lineage must not take the 16 hex
        # characters of the content hash for itself, or every generation of a key with no lineage is a family of one and
        # none is ever superseded.
        base = "vcpkg-Linux-X64-" + "a" * 40 + "-" + HEX64
        old, new = "1111111111111111", "2222222222222222"
        done = self.run_plan(
            [
                cache(1, f"{base}-core-{old}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
                cache(2, f"{base}-core-{new}", "refs/heads/develop", "2026-10-02T00:00:00Z"),
                cache(3, f"{base}-{old}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
                cache(4, f"{base}-{new}", "refs/heads/develop", "2026-10-02T00:00:00Z"),
                cache(5, f"{base}-qt-{new}", "refs/heads/develop", "2026-10-03T00:00:00Z"),
                cache(6, f"{base}-core", "refs/heads/other", "2026-10-01T00:00:00Z"),
            ],
            ["refs/heads/develop", "refs/heads/other"],
            "--grace-minutes",
            "0",
        )
        self.assertEqual(done.returncode, 0, done.stderr)
        # The plan table cuts a key at 90 characters, which is before the end of these, so the older generation of each of the
        # two families goes (two rows), and what stays is told by the table of families: the lineage `core` has the newer
        # entry of develop and the one of the other branch, `qt` and the key with no lineage have one each.
        self.assertEqual([r[0] for r in self.dropped(done.stdout)], ["superseded", "superseded"])
        self.assertIn("| vcpkg:Linux-X64-core | 2 | 2 MB |", done.stdout)
        self.assertIn("| vcpkg:Linux-X64 | 1 | 1 MB |", done.stdout)
        self.assertIn("| vcpkg:Linux-X64-qt | 1 | 1 MB |", done.stdout)

    def test_older_generations_of_an_apt_package_cache_are_superseded_per_kind(self):
        # apt-debs-<OS>-<ARCH>-<gcc-N | llvm-N | qt-deps>-<discriminator>: a restore asks for one exact key, so once the
        # discriminator has moved (an image version, a week, none at all on the keys of v0.1.34) the older entries of the
        # kind restore for nobody. The newest of each kind stays, per ref.
        keys = {
            "llvm-old": "apt-debs-Linux-X64-llvm-23-",
            "llvm-w47": "apt-debs-Linux-X64-llvm-23-week-2026-47",
            "llvm-w48": "apt-debs-Linux-X64-llvm-23-week-2026-48",
            "gcc-image": "apt-debs-Linux-X64-gcc-16-20260518.1.0",
            "qt-old": "apt-debs-Linux-X64-qt-deps-",
            "qt-w48": "apt-debs-Linux-X64-qt-deps-week-2026-48",
            "llvm-24": "apt-debs-Linux-X64-llvm-24-week-2026-48",
        }
        done = self.run_plan(
            [
                cache(1, keys["llvm-old"], "refs/heads/develop", "2026-11-20T00:00:00Z"),
                cache(2, keys["llvm-w47"], "refs/heads/develop", "2026-11-23T00:00:00Z"),
                cache(3, keys["llvm-w48"], "refs/heads/develop", "2026-11-30T00:00:00Z"),
                cache(4, keys["gcc-image"], "refs/heads/develop", "2026-11-20T00:00:00Z"),
                cache(5, keys["qt-old"], "refs/heads/develop", "2026-11-20T00:00:00Z"),
                cache(6, keys["qt-w48"], "refs/heads/develop", "2026-11-30T00:00:00Z"),
                cache(7, keys["llvm-24"], "refs/heads/develop", "2026-11-30T00:00:00Z"),
                cache(8, keys["llvm-w47"], "refs/heads/other", "2026-11-23T00:00:00Z"),
            ],
            ["refs/heads/develop", "refs/heads/other"],
            "--grace-minutes",
            "0",
        )
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(
            sorted((r[0], r[1], r[2]) for r in self.dropped(done.stdout)),
            sorted(
                [
                    ("superseded", "refs/heads/develop", keys["llvm-old"]),
                    ("superseded", "refs/heads/develop", keys["llvm-w47"]),
                    ("superseded", "refs/heads/develop", keys["qt-old"]),
                ]
            ),
        )
        self.assertIn("| apt-debs:Linux-X64-llvm-23 | 2 |", done.stdout)  # the newest on develop and the one of the other branch
        self.assertIn("| apt-debs:Linux-X64-gcc-16 | 1 |", done.stdout)

    def test_the_apt_package_caches_of_two_ubuntu_releases_do_not_supersede_each_other(self):
        keys = {
            "2204": "apt-debs-Linux-X64-gcc-16-ubuntu22.04-week-2026-51",
            "2604-old": "apt-debs-Linux-X64-gcc-16-ubuntu26.04-week-2026-51",
            "2604": "apt-debs-Linux-X64-gcc-16-ubuntu26.04-week-2026-52",
            "2604-image": "apt-debs-Linux-X64-gcc-16-ubuntu26.04-20261122.23.1",
        }
        done = self.run_plan(
            [
                cache(1, keys["2204"], "refs/heads/develop", "2026-12-14T00:00:00Z"),
                cache(2, keys["2604-old"], "refs/heads/develop", "2026-12-15T00:00:00Z"),
                cache(3, keys["2604-image"], "refs/heads/develop", "2026-12-16T00:00:00Z"),
                cache(4, keys["2604"], "refs/heads/develop", "2026-12-21T00:00:00Z"),
            ],
            ["refs/heads/develop"],
            "--grace-minutes",
            "0",
        )
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(sorted(r[2] for r in self.dropped(done.stdout)), sorted([keys["2604-old"], keys["2604-image"]]))
        self.assertIn("| apt-debs:Linux-X64-gcc-16-ubuntu22.04 | 1 |", done.stdout)

    def test_purge_prefix_goes_on_every_ref(self):
        done = self.run_plan(
            [
                cache(1, f"vcpkg-binary-cache-x64-windows-{HEX16}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
                cache(2, f"vcpkg-binary-cache-x64-linux-{HEX16}", "refs/heads/develop", "2026-10-01T00:00:00Z"),
            ],
            ["refs/heads/develop"],
            "--purge",
            "vcpkg-binary-cache-x64-windows-",
        )
        self.assertEqual([r[0] for r in self.dropped(done.stdout)], ["purged"])

    def test_refuses_to_prune_on_a_list_with_no_branches(self):
        done = self.run_plan([cache(1, "setup-uv-x", "refs/heads/x", "2026-10-01T00:00:00Z")], ["refs/tags/v1"])
        self.assertEqual(done.returncode, 1)
        self.assertIn("refusing to prune", done.stderr)


if __name__ == "__main__":
    unittest.main()
