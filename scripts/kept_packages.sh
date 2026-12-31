#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# kept_packages.sh <package directory> <install script>
#
# Tells setup-gcc, setup-llvm and setup-qt if a self-hosted runner still has the packages of <install script> installed,
# and prints kept=true or kept=false for GITHUB_OUTPUT. The script leaves its own hash and the names of its packages
# in the file .installed in the package directory. The answer is good for 7 days, thus each runner gets the corrections of
# a compiler within a week. A changed script installs again, because its list of packages can be different.
#
# If the answer is false, the old .deb files are deleted. A runner that keeps its disk collects them from more than one
# week or system release, and apt then refuses the full set.

set -euo pipefail

dir="$1"
script="$2"
kept=false
if [ "${RUNNER_ENVIRONMENT:-}" = self-hosted ]; then
    mark="$dir/.installed"
    if [ -n "$(find "$mark" -mtime -7 2>/dev/null)" ] && [ "$(head -n 1 "$mark")" = "$(sha256sum < "$script")" ]; then
        mapfile -t -s 1 packages < "$mark"
        # dpkg-query fails for an unknown package, and also lists a package that was removed.
        if [ "${#packages[@]}" -gt 0 ] \
            && states="$(dpkg-query --show --showformat='${db:Status-Status}\n' "${packages[@]}" 2>/dev/null)" \
            && ! grep -qvx installed <<< "$states"; then
            kept=true
        fi
    fi
    if [ "$kept" = false ]; then rm -f "$dir"/*.deb "$dir/.new" "$mark"; fi
fi
echo "kept=$kept"
