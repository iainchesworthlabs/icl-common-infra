#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# run_cpack.sh <build dir> <config or ""> <stage> <output> [cpack options...]
set -euo pipefail
build=$1 config=$2 stage=$3 output=$4
shift 4
options=("$@") # Bash 3.2 of macOS stops at an empty array, thus the ${options[@]+...} below
if [ -n "$config" ]; then options+=(-C "$config"); fi
# The copy of a stage loses the links in a macOS framework, so there CPack uses the install rules.
if [ "$(uname -s)" != Darwin ]; then
  stage=$(cd "$stage" && pwd)
  if command -v cygpath > /dev/null; then stage=$(cygpath -m "$stage"); fi
  options+=(-D "ICL_PACKAGE_STAGE=$stage")
fi
if command -v cygpath > /dev/null; then output=$(cygpath -m "$output"); fi
rm -rf "$output"
cmake_path=$(command -v cmake)
# Not `cpack` from the path: Chocolatey has a program with the same name.
"$(dirname "$cmake_path")/cpack" --config "$build/CPackConfig.cmake" -B "$output" ${options[@]+"${options[@]}"}
