#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Keep the Qt kit of setup-qt on a self-hosted runner, so that the next job does not download it again.

    kept_qt.py find <version> <modules>    print dir= and kept= for GITHUB_OUTPUT; if the kit is there, set the variables
                                           that install-qt-action sets
    kept_qt.py keep <dir>                  after the installation: record the kit that QT_ROOT_DIR names

A kit is in ~/.cache/icl-qt/<version>-<hash of the modules>. Its file kit.json has the number and the total size of the
files. If they are different in the next job (a cleaner deleted files, or a job was stopped during the installation), the
folder is deleted and the kit is installed again. A kit that no job used for 14 days is deleted too.
"""
import hashlib
import json
import os
import shutil
import sys
import time
from pathlib import Path

RECORD = "kit.json"
UNUSED_DAYS = 14


def measure(kit: Path) -> list[int]:
    sizes = [os.lstat(Path(folder) / name).st_size for folder, _, names in os.walk(kit) for name in names]
    return [len(sizes), sum(sizes)]


def read_kit(folder: Path) -> Path | None:
    """The kit in this folder, or None if it is not complete."""
    try:
        record = json.loads((folder / RECORD).read_text(encoding="utf-8"))
        kit = folder / record["kit"]
        return kit if measure(kit) == record["size"] else None
    except (OSError, ValueError, KeyError):
        return None


def set_variables(kit: Path) -> None:
    """The variables that install-qt-action sets for Qt 6."""
    lists = {"LD_LIBRARY_PATH": kit / "lib"} if sys.platform == "linux" else {}
    if sys.platform != "win32":
        lists["PKG_CONFIG_PATH"] = kit / "lib/pkgconfig"
    values = {name: os.pathsep.join(filter(None, [os.environ.get(name), str(path)])) for name, path in lists.items()}
    values |= {"QT_ROOT_DIR": str(kit), "QT_PLUGIN_PATH": str(kit / "plugins"), "QML2_IMPORT_PATH": str(kit / "qml")}
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as file:
        file.writelines(f"{name}={value}\n" for name, value in values.items())
    with open(os.environ["GITHUB_PATH"], "a", encoding="utf-8") as file:
        file.write(f"{kit / 'bin'}\n")


def find(version: str, modules: str) -> None:
    store = Path.home() / ".cache/icl-qt"
    folder = store / f"{version}-{hashlib.sha256(' '.join(sorted(modules.split())).encode()).hexdigest()[:12]}"
    for other in store.glob("*"):
        record = other / RECORD
        if other != folder and (not record.exists() or record.stat().st_mtime < time.time() - UNUSED_DAYS * 24 * 3600):
            shutil.rmtree(other, ignore_errors=True)
    kit = read_kit(folder)
    if kit:
        os.utime(folder / RECORD)
        set_variables(kit)
    else:
        shutil.rmtree(folder, ignore_errors=True)
    print(f"dir={folder}")
    print(f"kept={str(kit is not None).lower()}")


def keep(folder: Path) -> None:
    kit = Path(os.environ["QT_ROOT_DIR"])
    record = {"kit": kit.relative_to(folder).as_posix(), "size": measure(kit)}
    (folder / RECORD).write_text(json.dumps(record), encoding="utf-8")


if __name__ == "__main__":
    if sys.argv[1] == "find":
        find(*sys.argv[2:4])
    else:
        keep(Path(sys.argv[2]))
