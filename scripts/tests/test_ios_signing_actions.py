# SPDX-License-Identifier: GPL-3.0-or-later
"""The shell of `import-ios-signing` and `export-ios-ipa`, run with the Apple tools replaced by small fakes.

It covers what is plain shell: the reading of `extra-profiles`, the checks of each profile, the outputs, the clean-up and the
export options. It cannot cover what Apple's tools do (`security`, `PlistBuddy`, `xcodebuild`): a real macOS run does.
"""

import base64
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ACTIONS = Path(__file__).resolve().parents[2] / "actions"
BASH = shutil.which("bash")
TEAM = "TEAM123456"

STUBS = {
    "security": """#!/bin/bash
case "$1" in
  cms) cat "${@: -1}" ;;
  find-identity) echo '  1) ABC "Apple Distribution: Test"' ;;
  list-keychains) echo '"/tmp/login.keychain-db"' ;;
  *) : ;;
esac
""",
    "PlistBuddy": """#!/bin/bash
f="${@: -1}"; key="$2"
get() { grep "^$1=" "$f" | head -n 1 | cut -d= -f2-; }
case "$key" in
  "Print :UUID") get UUID ;;
  "Print :Name") get Name ;;
  "Print :TeamIdentifier:0") get Team ;;
  "Print :Entitlements:application-identifier") get AppID ;;
  "Print :ProvisionedDevices")
    n="$(get Devices)"; [ "$n" -gt 0 ] || exit 1
    echo "Array {"; for i in $(seq 1 "$n"); do echo "    UDID$i"; done; echo "}" ;;
esac
""",
    "plutil": """#!/bin/bash
grep '^Expires=' "${@: -1}" | cut -d= -f2-
""",
    "openssl": "#!/bin/bash\necho 0123456789abcdef0123456789abcdef0123456789abcdef\n",
    "xcodebuild": """#!/bin/bash
case "$1" in
  archive) for a in "$@"; do last="$a"; done; mkdir -p "$last/Products/Applications/X.app" ;;
  -exportArchive) while [ $# -gt 0 ]; do case "$1" in -exportPath) p="$2" ;; -exportOptionsPlist) cp "$2" "$p.options.plist" ;; esac; shift; done
                  mkdir -p "$p"; : > "$p/X.ipa" ;;
esac
""",
}


def run_block(action: str) -> str:
    """The text of the one `run: |` block of an action, without its indentation."""
    lines = (ACTIONS / action / "action.yml").read_text(encoding="utf-8").splitlines()
    start = lines.index("      run: |")
    block = []
    for line in lines[start + 1 :]:
        if line.strip() and not line.startswith("        "):
            break
        block.append(line[8:])
    return "\n".join(block) + "\n"


def fake_profile(name: str, uuid: str, team: str, appid: str, expires: str = "2099-01-01T00:00:00Z", devices: int = 0) -> str:
    lines = [f"Name={name}", f"UUID={uuid}", f"Team={team}", f"AppID={team}.{appid}", f"Expires={expires}", f"Devices={devices}"]
    return base64.b64encode("\n".join(lines).encode()).decode()


def exists(path: str) -> bool:
    return subprocess.run([BASH, "-c", '[ -e "$1" ]', "x", str(path)], check=False).returncode == 0


class Manifests(unittest.TestCase):
    """What GitHub reads before it runs a step, which the fakes of the shell tests below never see."""

    def test_no_text_of_an_input_is_an_expression(self) -> None:
        # GitHub evaluates `${{ ... }}` anywhere in an action's manifest, a description included, and refuses the whole action
        # when the expression names something that does not exist there (v0.1.38 of import-ios-signing did: "Unrecognized
        # named-value: 'secrets'", at "Set up job", before any step ran). Only the outputs and the steps may use expressions.
        for action in ("import-ios-signing", "export-ios-ipa", "upload-testflight"):
            with self.subTest(action):
                lines = (ACTIONS / action / "action.yml").read_text(encoding="utf-8").splitlines()
                inputs = lines[lines.index("inputs:") : lines.index("outputs:") if "outputs:" in lines else lines.index("runs:")]
                found = [line for line in inputs if "${{" in line]
                self.assertEqual(found, [], "an expression in the text of an input")

    def test_the_description_of_the_action_is_not_an_expression_either(self) -> None:
        for action in ("import-ios-signing", "export-ios-ipa", "upload-testflight"):
            with self.subTest(action):
                lines = (ACTIONS / action / "action.yml").read_text(encoding="utf-8").splitlines()
                head = lines[: lines.index("inputs:")]
                self.assertEqual([line for line in head if "${{" in line], [])


@unittest.skipIf(BASH is None, "needs bash")
class Actions(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        for name, body in STUBS.items():
            (self.bin / name).write_text(body, newline="\n")
            (self.bin / name).chmod(0o755)  # Linux will not run a fake without it; Windows does not mind
        self.runner = self.tmp / "runner"
        self.runner.mkdir()
        (self.tmp / "home").mkdir()
        (self.tmp / "output").write_text("")
        self.main = fake_profile("Main Store", "AAAA-1", TEAM, "com.example.app")
        self.watch = fake_profile("Watch Store & Co", "BBBB-2", TEAM, "com.example.app.watch")
        self.ext = fake_profile("Ext Store", "CCCC-3", TEAM, "com.example.app.ext")

    def run_action(self, action: str, env: dict[str, str]) -> subprocess.CompletedProcess:
        source = run_block(action).replace("/usr/libexec/PlistBuddy", f'"{(self.bin / "PlistBuddy").as_posix()}"')
        script = self.tmp / f"{action}.sh"
        script.write_text(source, newline="\n")
        full = dict(os.environ)
        full.update({"RUNNER_TEMP": self.runner.as_posix(), "HOME": (self.tmp / "home").as_posix(),
                     "GITHUB_OUTPUT": (self.tmp / "output").as_posix(), "PATH": self.bin.as_posix() + os.pathsep + full["PATH"]})
        full.update(env)
        return subprocess.run([BASH, script.as_posix()], env=full, capture_output=True, text=True, cwd=self.tmp, check=False)

    def import_env(self, **more: str) -> dict[str, str]:
        env = {"CERT_B64": base64.b64encode(b"x").decode(), "CERT_PASSWORD": "pw", "METHOD": "app-store", "REMOVE": "false",
               "PROFILE_B64": self.main, "BUNDLE_ID": "com.example.app", "EXTRA_PROFILES": ""}
        env.update(more)
        return env

    def installed(self) -> list[str]:
        return (self.runner / "icl-ios-profile-path").read_text().splitlines()

    def test_no_extra_profile_leaves_the_outputs_as_they_were(self) -> None:
        result = self.run_action("import-ios-signing", self.import_env())
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        out = (self.tmp / "output").read_text()
        self.assertIn("team-id=TEAM123456\n", out)
        self.assertIn("profile-name=Main Store\n", out)
        self.assertIn("extra-profiles=\n", out)
        self.assertEqual(len(self.installed()), 1)
        self.assertTrue(exists(self.installed()[0]))

    def test_extra_profiles_are_installed_and_named_in_the_output(self) -> None:
        extra = f"\n  com.example.app.watch:{self.watch}  \n\ncom.example.app.ext:{self.ext}\n"
        result = self.run_action("import-ios-signing", self.import_env(EXTRA_PROFILES=extra))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        out = (self.tmp / "output").read_text()
        self.assertIn("extra-profiles<<ICL_EXTRA_PROFILES_END\ncom.example.app.watch=Watch Store & Co\n"
                      "com.example.app.ext=Ext Store\nICL_EXTRA_PROFILES_END\n", out)
        paths = self.installed()
        self.assertEqual(len(paths), 3)
        self.assertTrue(all(exists(p) for p in paths))
        self.assertEqual(list(self.runner.glob("icl-*.mobileprovision")), [])
        self.assertEqual(list(self.runner.glob("icl-profile-*")), [])

    def test_remove_deletes_every_profile_it_installed(self) -> None:
        extra = f"com.example.app.watch:{self.watch}\n"
        self.assertEqual(self.run_action("import-ios-signing", self.import_env(EXTRA_PROFILES=extra)).returncode, 0)
        paths = self.installed()
        result = self.run_action("import-ios-signing", self.import_env(REMOVE="true", CERT_B64="", CERT_PASSWORD="", PROFILE_B64="", BUNDLE_ID=""))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(any(exists(p) for p in paths))
        self.assertFalse((self.runner / "icl-ios-profile-path").exists())

    def test_remove_reads_the_old_file_of_one_path_with_no_newline(self) -> None:
        old = self.tmp / "home" / "old.mobileprovision"
        old.write_text("x")
        (self.runner / "icl-ios-profile-path").write_text(old.as_posix())
        result = self.run_action("import-ios-signing", self.import_env(REMOVE="true"))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(old.exists())

    def test_a_bad_extra_profile_stops_the_job_and_names_its_bundle(self) -> None:
        cases = {
            "an empty secret": ("com.example.app.watch:", "The profile for com.example.app.watch is empty"),
            "no colon": ("com.example.app.watch", "is not '<bundle id>:<base64"),
            "another App ID": (f"com.example.app.other:{self.watch}", "not TEAM123456.com.example.app.other"),
            "another team": (f"com.example.app.watch:{fake_profile('W', 'U', 'OTHERTEAM1', 'com.example.app.watch')}",
                             "belongs to team OTHERTEAM1"),
            "expired": (f"com.example.app.watch:{fake_profile('W', 'U', TEAM, 'com.example.app.watch', expires='2000-01-01T00:00:00Z')}",
                        "for com.example.app.watch expired"),
            "a device list": (f"com.example.app.watch:{fake_profile('W', 'U', TEAM, 'com.example.app.watch', devices=2)}",
                              "for com.example.app.watch lists 2 device"),
        }
        for label, (extra, needle) in cases.items():
            with self.subTest(label):
                result = self.run_action("import-ios-signing", self.import_env(EXTRA_PROFILES=extra))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(needle, result.stdout)

    def test_the_main_profile_is_still_checked_for_its_bundle(self) -> None:
        result = self.run_action("import-ios-signing", self.import_env(BUNDLE_ID="com.example.other"))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not TEAM123456.com.example.other", result.stdout)

    def export_env(self, extra: str) -> dict[str, str]:
        return {"PROJECT": "p.xcodeproj", "SCHEME": "s", "BUNDLE_ID": "com.example.app", "TEAM_ID": TEAM, "PROFILE_NAME": "Main Store",
                "METHOD": "app-store", "OUTPUT": (self.tmp / "dist" / "App.ipa").as_posix(), "MANIFEST_URL": "", "MANIFEST_TITLE": "",
                "MANIFEST_VERSION": "", "EXTRA_PROFILES": extra}

    def options(self) -> dict:
        return plistlib.loads((self.runner / "export.options.plist").read_bytes())

    def test_export_options_list_only_the_main_profile_without_extras(self) -> None:
        result = self.run_action("export-ios-ipa", self.export_env(""))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.options()["provisioningProfiles"], {"com.example.app": "Main Store"})

    def test_export_options_list_each_extra_profile(self) -> None:
        extra = "com.example.app.watch=Watch Store & Co\n\ncom.example.app.ext=Ext Store\n"
        result = self.run_action("export-ios-ipa", self.export_env(extra))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        options = self.options()
        self.assertEqual(options["provisioningProfiles"], {"com.example.app": "Main Store",
                                                           "com.example.app.watch": "Watch Store & Co",
                                                           "com.example.app.ext": "Ext Store"})
        self.assertEqual(options["method"], "app-store-connect")
        self.assertEqual(options["teamID"], TEAM)

    def test_export_refuses_a_line_that_is_not_a_bundle_and_a_name(self) -> None:
        for bad in ("nonsense", "=name", "bundle="):
            with self.subTest(bad):
                result = self.run_action("export-ios-ipa", self.export_env(bad))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("extra-profiles", result.stdout)


if __name__ == "__main__":
    unittest.main()
