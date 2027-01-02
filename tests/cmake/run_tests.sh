#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Smoke tests for the CMake modules. Needs cmake and a C++ compiler.
set -euo pipefail

# The modules read these; a developer machine that sets them would change the result.
unset ICL_VCPKG_STORE ICL_VCPKG_MIRROR ICL_QT_ROOT QT_ROOT_DIR QTDIR VCPKG_ROOT

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
modules="$(cd "$here/../../cmake" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "pass  $*"; }

# --- IclVcpkgRoot -----------------------------------------------------------
mkdir -p "$work/fake/scripts/buildsystems" && touch "$work/fake/scripts/buildsystems/vcpkg.cmake"
mkdir -p "$work/vcpkg-proj"
cat > "$work/vcpkg-proj/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
list(APPEND CMAKE_MODULE_PATH "$modules")
include(IclVcpkgRoot)
icl_resolve_vcpkg("\${CMAKE_SOURCE_DIR}" DEMO)
project(demo NONE)
message(STATUS "TOOLCHAIN=\${CMAKE_TOOLCHAIN_FILE}")
CM
out="$(DEMO_VCPKG_ROOT="$work/fake" cmake -S "$work/vcpkg-proj" -B "$work/b1" 2>&1)"
echo "$out" | grep -q "TOOLCHAIN=$work/fake/scripts/buildsystems/vcpkg.cmake" || fail "project vcpkg root"
pass "vcpkg: <P>_VCPKG_ROOT"
out="$(VCPKG_ROOT="$work/fake" cmake -S "$work/vcpkg-proj" -B "$work/b2" 2>&1)"
echo "$out" | grep -q "TOOLCHAIN=$work/fake" || fail "VCPKG_ROOT"
pass "vcpkg: VCPKG_ROOT"
if cmake -S "$work/vcpkg-proj" -B "$work/b3" -DVCPKG_TARGET_TRIPLET=x64-linux >/dev/null 2>&1; then fail "missing vcpkg should stop the configure"; fi
pass "vcpkg: stops when none is set and a triplet asks for it"

# --- FindQt6 ----------------------------------------------------------------
mkdir -p "$work/qt/6.12.0/gcc_64/lib/cmake/Qt6" "$work/qt2/6.12.0/gcc_64/lib/cmake/Qt6"
echo 'set(Qt6_FOUND TRUE)' | tee "$work/qt/6.12.0/gcc_64/lib/cmake/Qt6/Qt6Config.cmake" > "$work/qt2/6.12.0/gcc_64/lib/cmake/Qt6/Qt6Config.cmake"
mkdir -p "$work/qt-proj"
cat > "$work/qt-proj/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(t NONE)
list(APPEND CMAKE_MODULE_PATH "$modules")
set(ICL_PROJECT_PREFIX DEMO)
find_package(Qt6 REQUIRED)
CM
out="$(ICL_QT_ROOT="$work/qt" cmake -S "$work/qt-proj" -B "$work/q1" 2>&1)"
echo "$out" | grep -q "auto-detected prebuilt Qt6 at $work/qt/" || fail "ICL_QT_ROOT"
pass "qt: ICL_QT_ROOT"
out="$(DEMO_QT_ROOT="$work/qt2" ICL_QT_ROOT="$work/qt" cmake -S "$work/qt-proj" -B "$work/q2" 2>&1)"
echo "$out" | grep -q "auto-detected prebuilt Qt6 at $work/qt2/" || fail "project root should win"
pass "qt: <P>_QT_ROOT beats ICL_QT_ROOT"
if DEMO_QT_ROOT=/nonexistent cmake -S "$work/qt-proj" -B "$work/q3" >/dev/null 2>&1; then fail "bad root should fail"; fi
pass "qt: a root with no kit is an error"

# --- build options ----------------------------------------------------------
mkdir -p "$work/opt/src/platform/linux"
echo 'int platform_value() { return 1; }' > "$work/opt/src/platform/linux/p.cpp"
echo 'int platform_value(); int main() { return platform_value() - 1; }' > "$work/opt/main.cpp"
cat > "$work/opt/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(t CXX)
list(APPEND CMAKE_MODULE_PATH "$modules")
include(IclSanitizers)
include(IclWarnings)
include(IclHardening)
set(ICL_TRACY_RELEASE_OPT_OUT "a test program")
include(IclTracy)
include(IclCoverage)
include(IclPlatform)
add_executable(t main.cpp)
icl_platform_sources(t)
target_link_libraries(t PRIVATE icl::warnings icl::hardening icl::tracy icl::coverage)
CM
for opt in "-DICL_SANITIZERS=address,undefined" "-DICL_SANITIZERS=thread" "-DICL_ENABLE_COVERAGE=ON" ""; do
  d="$work/o-$(echo "$opt" | tr -c 'A-Za-z' _)"
  cmake -S "$work/opt" -B "$d" -DCMAKE_BUILD_TYPE=Release $opt >/dev/null
  cmake --build "$d" >/dev/null
  "$d/t" || fail "run with '$opt'"
  pass "build and run: ${opt:-defaults}"
done
if cmake -S "$work/opt" -B "$work/c1" -DICL_SANITIZERS=thread -DICL_ENABLE_TRACY=ON >/dev/null 2>&1; then fail "sanitizer + tracy"; fi
pass "sanitizers and Tracy cannot be combined"
if cmake -S "$work/opt" -B "$work/c2" -DICL_SANITIZERS=thread,address >/dev/null 2>&1; then fail "thread + address"; fi
pass "thread and address cannot be combined"
# --- Tracy ------------------------------------------------------------------
# A stand-in for the Tracy package, with the client options that the port exports.
mkdir -p "$work/tracy/pkg" "$work/tracy/proj"
cat > "$work/tracy/pkg/TracyConfig.cmake" <<'CM'
add_library(Tracy::TracyClient INTERFACE IMPORTED)
set_target_properties(Tracy::TracyClient PROPERTIES INTERFACE_COMPILE_DEFINITIONS "${FAKE_TRACY_OPTIONS}")
CM
cat > "$work/tracy/proj/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(t NONE)
list(APPEND CMAKE_MODULE_PATH "$modules")
include(IclTracy)
message(STATUS "TRACY=\${ICL_ENABLE_TRACY}")
CM
good="TRACY_MANUAL_LIFETIME;TRACY_ON_DEMAND;TRACY_NO_CODE_TRANSFER;TRACY_TIMER_FALLBACK;TRACY_NO_BROADCAST"
# tracy_case <what> <ok|fail> <TRACY=ON|TRACY=OFF|-> <text in the output, or "quiet" for no warning> <cmake arguments...>
tracy_case() {
  local what="$1" result="$2" state="$3" text="$4" out status=ok
  shift 4
  rm -rf "$work/tracy/b"
  out="$(cmake --no-warn-unused-cli -S "$work/tracy/proj" -B "$work/tracy/b" -DTracy_DIR="$work/tracy/pkg" "$@" 2>&1)" || status=fail
  out="$(echo "$out" | tr -s ' \n' ' ')"   # CMake wraps its messages
  [ "$status" = "$result" ] || fail "tracy: $what: $status"
  if [ "$state" != - ]; then [[ "$out" == *"$state"* ]] || fail "tracy: $what: not $state"; fi
  if [ "$text" = quiet ]; then
    [[ "$out" != *"CMake Warning"* ]] || fail "tracy: $what: unexpected warning: $out"
  else
    [[ "$out" == *"$text"* ]] || fail "tracy: $what: no '$text' in: $out"
  fi
  pass "tracy: $what"
}
feature=-DVCPKG_MANIFEST_FEATURES=profiling
release=-DCMAKE_BUILD_TYPE=Release
debug=-DCMAKE_BUILD_TYPE=Debug
tracy_case "the feature turns it on in Debug" ok TRACY=ON quiet $debug $feature "-DFAKE_TRACY_OPTIONS=$good"
tracy_case "the feature turns it on in Release" ok TRACY=ON quiet $release $feature "-DFAKE_TRACY_OPTIONS=$good"
tracy_case "a release build without it gives a warning" ok TRACY=OFF "has no Tracy profiler in it" $release
tracy_case "a Debug build without it does not" ok TRACY=OFF quiet $debug
tracy_case "an opt-out keeps it out of a release build" ok TRACY=OFF quiet $release $feature "-DICL_TRACY_RELEASE_OPT_OUT=no ports"
tracy_case "an opt-out keeps it in a Debug build" ok TRACY=ON quiet $debug $feature "-DICL_TRACY_RELEASE_OPT_OUT=no ports" "-DFAKE_TRACY_OPTIONS=$good"
tracy_case "a profiling build of an opt-out is not for distribution" ok TRACY=ON "Do not distribute it" $release -DICL_ENABLE_TRACY=ON "-DICL_TRACY_RELEASE_OPT_OUT=no ports" "-DFAKE_TRACY_OPTIONS=$good"
tracy_case "a coverage build leaves it out" ok TRACY=OFF quiet $release $feature -DICL_ENABLE_COVERAGE=ON
tracy_case "a sanitizer build leaves it out" ok TRACY=OFF quiet $release $feature -DICL_SANITIZERS=thread
tracy_case "a release client that starts by itself is refused" fail - "without TRACY_MANUAL_LIFETIME" $release $feature "-DFAKE_TRACY_OPTIONS=${good/TRACY_MANUAL_LIFETIME;/}"
tracy_case "a release client that always records is refused" fail - "without TRACY_ON_DEMAND" $release $feature "-DFAKE_TRACY_OPTIONS=${good/TRACY_ON_DEMAND;/}"
tracy_case "a client without options is allowed in Debug, with a warning" ok TRACY=ON "TRACY_MANUAL_LIFETIME" $debug $feature
tracy_case "a client that sends files gives a warning" ok TRACY=ON "read the person's files" $release $feature "-DFAKE_TRACY_OPTIONS=${good/TRACY_NO_CODE_TRANSFER;/}"
tracy_case "a client that can end the program gives a warning" ok TRACY=ON "invariant TSC" $release $feature "-DFAKE_TRACY_OPTIONS=${good/TRACY_TIMER_FALLBACK;/}"
tracy_case "a client that announces itself gives a warning" ok TRACY=ON "announces itself" $release $feature "-DFAKE_TRACY_OPTIONS=${good/;TRACY_NO_BROADCAST/}"
tracy_case "a client for this computer only may announce itself to it" ok TRACY=ON quiet $release $feature "-DFAKE_TRACY_OPTIONS=${good/TRACY_NO_BROADCAST/TRACY_ONLY_LOCALHOST}"

# --- platform sources ---------------------------------------------------------
mkdir -p "$work/plat/src/platform/linux" "$work/plat/src/platform/posix"
echo 'int own() { return FROM_FRAGMENT; }' > "$work/plat/src/platform/linux/own.cpp"
echo 'int shared() { return 2; }' > "$work/plat/src/platform/posix/shared.cpp"
# shellcheck disable=SC2016 # CMake expands ${target}, not the shell
echo 'target_compile_definitions(${target} PRIVATE FROM_FRAGMENT=1)' > "$work/plat/src/platform/linux/platform.cmake"
echo 'int own(); int shared(); int main() { return own() + shared() - 3; }' > "$work/plat/main.cpp"
cat > "$work/plat/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(t CXX)
list(APPEND CMAKE_MODULE_PATH "$modules")
include(IclPlatform)
add_executable(t main.cpp)
icl_platform_sources(t)
CM
cmake -S "$work/plat" -B "$work/plat-b" >/dev/null || fail "platform: configure"
cmake --build "$work/plat-b" >/dev/null || fail "platform: build with the posix directory and platform.cmake"
"$work/plat-b/t" || fail "platform: run"
pass "platform: the posix directory and platform.cmake are used"

# --- generated sources ------------------------------------------------------
mkdir -p "$work/gen"
echo 'int gen(); int main() { return gen(); }' > "$work/gen/main.cpp"
for relax in ON OFF; do
  cat > "$work/gen/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(t CXX)
list(APPEND CMAKE_MODULE_PATH "$modules")
include(IclWarnings)
file(WRITE "\${CMAKE_CURRENT_BINARY_DIR}/gen.cpp" "int gen() { int unused_value = 1; return 0; }\n")
add_executable(t main.cpp "\${CMAKE_CURRENT_BINARY_DIR}/gen.cpp")
target_link_libraries(t PRIVATE icl::warnings)
if("$relax")
  icl_relax_generated_warnings(t)
endif()
CM
  d="$work/gen-$relax"
  cmake -S "$work/gen" -B "$d" >/dev/null
  if [ "$relax" = ON ]; then
    cmake --build "$d" >/dev/null 2>&1 || fail "generated source should build once relaxed"
    pass "warnings: generated sources compile when relaxed"
  else
    if cmake --build "$d" >/dev/null 2>&1; then fail "generated source should fail the strict set"; fi
    pass "warnings: generated sources fail the strict set otherwise"
  fi
done
# --- notices, source information and the Qt application install -----------------
# A stand-in for Qt's deploy command: the real one needs a Qt kit. It puts a plugin and the debugging
# plugin directory where Qt would, so the removal of qmltooling can be checked.
mkdir -p "$work/qtapp/vcpkg/share/zlib" "$work/qtapp/vcpkg/share/catch2" "$work/qtapp/LICENSES"
echo "zlib licence text" > "$work/qtapp/vcpkg/share/zlib/copyright"
echo "catch2 licence text" > "$work/qtapp/vcpkg/share/catch2/copyright"
echo "GPL text" > "$work/qtapp/LICENSE"
echo "GPL text" > "$work/qtapp/LICENSES/GPL-3.0-or-later.txt"
echo 'int main() { return 0; }' > "$work/qtapp/main.cpp"
cat > "$work/qtapp/vcpkg.json" <<JSON
{ "name": "demo", "version": "1.2.3",
  "dependencies": [ "zlib", "catch2", { "name": "vcpkg-cmake", "host": true }, { "name": "fmt", "platform": "!windows" } ] }
JSON
mkdir -p "$work/qtapp/vcpkg/share/fmt" && echo "fmt licence text" > "$work/qtapp/vcpkg/share/fmt/copyright"
cat > "$work/qtapp/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(demo VERSION 1.2.3 HOMEPAGE_URL "https://example.org/demo" LANGUAGES CXX)
list(APPEND CMAKE_MODULE_PATH "$modules")
set(Qt6_VERSION 6.12.0)
function(qt_generate_deploy_qml_app_script)
    cmake_parse_arguments(A "NO_UNSUPPORTED_PLATFORM_ERROR;NO_TRANSLATIONS" "TARGET;OUTPUT_SCRIPT" "" \${ARGN})
    set(\${A_OUTPUT_SCRIPT} "\${CMAKE_CURRENT_BINARY_DIR}/fake_deploy.cmake" PARENT_SCOPE)
    file(WRITE "\${CMAKE_CURRENT_BINARY_DIR}/fake_deploy.cmake" "
        file(MAKE_DIRECTORY \"\\\$ENV{DESTDIR}\\\${CMAKE_INSTALL_PREFIX}/plugins/platforms\"
                            \"\\\$ENV{DESTDIR}\\\${CMAKE_INSTALL_PREFIX}/plugins/qmltooling\")
        file(WRITE \"\\\$ENV{DESTDIR}\\\${CMAKE_INSTALL_PREFIX}/plugins/platforms/libq.so\" x)
        file(WRITE \"\\\$ENV{DESTDIR}\\\${CMAKE_INSTALL_PREFIX}/plugins/qmltooling/libdbg.so\" x)")
endfunction()
include(IclQtApp)
add_executable(app main.cpp)
set_target_properties(app PROPERTIES OUTPUT_NAME demo)
icl_install_qt_app(app BUNDLE_IDENTIFIER org.example.demo DISPLAY_NAME Demo
    LOCAL_NETWORK_USAGE "Demo connects to the box & shows its data."
    NOTICE_EXCLUDE catch2)
get_target_property(window app WIN32_EXECUTABLE)
message(STATUS "WINDOW=\${window} DIRS=\${ICL_APP_PROGRAM_DIR},\${ICL_APP_DATA_DIR} BUILD=\${ICL_APP_BUILD_DATA_DIR}")
CM
git -C "$work/qtapp" init -q && git -C "$work/qtapp" -c user.name=t -c user.email=t@example.org add -A \
  && git -C "$work/qtapp" -c user.name=t -c user.email=t@example.org commit -q -m init
commit="$(git -C "$work/qtapp" rev-parse HEAD)"
cmake -S "$work/qtapp" -B "$work/qtapp-b" -DVCPKG_INSTALLED_DIR="$work/qtapp" -DVCPKG_TARGET_TRIPLET=vcpkg >"$work/qtapp.log" \
  || fail "qt app: configure"
grep -qF "WINDOW=ON DIRS=bin,bin BUILD=\$<TARGET_FILE_DIR:app>" "$work/qtapp.log" || fail "qt app: window program and directories"
python3 - "$work/qtapp-b/app-Info.plist.in" <<'PY' || fail "qt app: property list"
import plistlib, sys
with open(sys.argv[1], "rb") as file:
    plist = plistlib.load(file)
assert plist["NSLocalNetworkUsageDescription"] == "Demo connects to the box & shows its data."
assert plist["CFBundleIdentifier"] == "${MACOSX_BUNDLE_GUI_IDENTIFIER}"
assert "NSDocumentsFolderUsageDescription" not in plist
PY
pass "qt app: window program, directories and the sentences for macOS"
cmake --build "$work/qtapp-b" >/dev/null || fail "qt app: build"
cmake --install "$work/qtapp-b" --prefix "$work/qtapp-i" >/dev/null || fail "qt app: install"
doc="$work/qtapp-i/share/doc/demo"
for f in LICENSE LICENSES/GPL-3.0-or-later.txt THIRD-PARTY-NOTICES.txt SOURCE.txt; do
  test -f "$doc/$f" || fail "qt app: $f is not installed"
done
test -x "$work/qtapp-i/bin/demo" || fail "qt app: program is not installed"
test -f "$work/qtapp-i/plugins/platforms/libq.so" || fail "qt app: deployed plugins must stay"
test ! -e "$work/qtapp-i/plugins/qmltooling" || fail "qt app: qmltooling must be removed"
pass "qt app: install layout, licence files, qmltooling removed"
grep -q "zlib licence text" "$doc/THIRD-PARTY-NOTICES.txt" || fail "notices: zlib"
grep -q "fmt licence text" "$doc/THIRD-PARTY-NOTICES.txt" || fail "notices: fmt"
if grep -q "catch2 licence text" "$doc/THIRD-PARTY-NOTICES.txt"; then fail "notices: excluded package present"; fi
if grep -q "vcpkg-cmake" "$doc/THIRD-PARTY-NOTICES.txt"; then fail "notices: host package present"; fi
grep -q "Qt 6.12.0" "$doc/THIRD-PARTY-NOTICES.txt" || fail "notices: Qt entry"
grep -q "qt-everywhere-src-6.12.0.tar.xz" "$doc/THIRD-PARTY-NOTICES.txt" || fail "notices: Qt source link"
pass "notices: runtime dependencies, Qt; no test or host packages"
grep -q "^Commit: $commit\$" "$doc/SOURCE.txt" || fail "source info: commit"
grep -q "^Demo 1.2.3\$" "$doc/SOURCE.txt" || fail "source info: name and version"
grep -q "https://download.qt.io/official_releases/qt/6.12/6.12.0/single/" "$doc/SOURCE.txt" || fail "source info: Qt source"
pass "source info: commit, version and Qt source"
cmake -S "$work/qtapp" -B "$work/qtapp-b" -DVCPKG_INSTALLED_DIR="$work/qtapp" -DVCPKG_TARGET_TRIPLET=vcpkg >/dev/null
cmake --install "$work/qtapp-b" --prefix "$work/qtapp-i2" >/dev/null
rm -rf "$work/qtapp/.git"
GITHUB_SHA=abc123 cmake --install "$work/qtapp-b" --prefix "$work/qtapp-i3" >/dev/null
grep -q "^Commit: abc123\$" "$work/qtapp-i3/share/doc/demo/SOURCE.txt" || fail "source info: GITHUB_SHA fallback"
(unset GITHUB_SHA; cmake --install "$work/qtapp-b" --prefix "$work/qtapp-i4" >/dev/null)
grep -q "^Commit: unknown\$" "$work/qtapp-i4/share/doc/demo/SOURCE.txt" || fail "source info: unknown"
pass "source info: GITHUB_SHA, then unknown"
rm "$work/qtapp/vcpkg/share/zlib/copyright"
if cmake -S "$work/qtapp" -B "$work/qtapp-b2" -DVCPKG_INSTALLED_DIR="$work/qtapp" -DVCPKG_TARGET_TRIPLET=vcpkg >"$work/missing.log" 2>&1; then
  fail "notices: a package with no licence file must stop the configure"
fi
tr '\n' ' ' < "$work/missing.log" | grep -q "no licence file.*zlib" || fail "notices: the error names the package"
pass "notices: a dependency with no licence file stops the configure"
# --- build information and components --------------------------------------------
info="$work/info"
mkdir -p "$info/installed/t/share/fmt" "$info/installed/t/share/helper" "$info/installed/t/share/catch2" "$info/installed/vcpkg/info"
printf 'Copyright (c) "A; B" [x] \\ C\r\n\tline two\f\nend \xc2\xa9\n' > "$info/installed/t/share/fmt/copyright"
echo '{ "packages": [ { "name": "fmt", "versionInfo": "12.1.0#3", "licenseConcluded": "MIT", "homepage": "https://example.org/fmt" }, { "name": "x" } ] }' \
  > "$info/installed/t/share/fmt/vcpkg.spdx.json"
printf 't/\nt/include/\nt/include/fmt/core.h\nt/share/fmt/copyright\n' > "$info/installed/vcpkg/info/fmt_12.1.0_t.list"
printf 't/\nt/share/helper/helper.cmake\n' > "$info/installed/vcpkg/info/helper_1_t.list"
printf 't/\nt/debug/lib/libcatch2.a\n' > "$info/installed/vcpkg/info/catch2_3_t.list"
printf 'other/include/x.h\n' > "$info/installed/vcpkg/info/hosttool_1_other.list"
echo "GPL text" > "$info/LICENSE"
echo 'int main() { return 0; }' > "$info/main.cpp"
cat > "$info/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(demo VERSION 1.2.3 HOMEPAGE_URL "https://example.org/demo" LANGUAGES CXX)
list(APPEND CMAKE_MODULE_PATH "$modules")
set(Qt6_VERSION 6.12.0)
function(qt_generate_deploy_qml_app_script)
    cmake_parse_arguments(A "NO_UNSUPPORTED_PLATFORM_ERROR;NO_TRANSLATIONS" "TARGET;OUTPUT_SCRIPT" "" \${ARGN})
    set(\${A_OUTPUT_SCRIPT} "\${CMAKE_CURRENT_BINARY_DIR}/fake_deploy.cmake" PARENT_SCOPE)
    file(WRITE "\${CMAKE_CURRENT_BINARY_DIR}/fake_deploy.cmake" "")
endfunction()
function(qt_add_resources target name)
    message(STATUS "RESOURCE \${target} \${name} \${ARGN}")
endfunction()
include(IclQtApp)
add_executable(demo main.cpp)
icl_install_qt_app(demo BUNDLE_IDENTIFIER org.example.demo DISPLAY_NAME Demo
    NOTICE_PACKAGES fmt NOTICE_EXCLUDE \${NOT_SHIPPED} BUILD_INFO demo)
CM
echo "/b*/" > "$info/.gitignore"
info_git() { git -C "$info" -c user.name=t -c user.email=t@example.org "$@"; }
info_git init -q && info_git add -A && info_git commit -q -m init
info_commit="$(info_git rev-parse HEAD)"
info_configure() {
  cmake -S "$info" -B "$info/$1" -DCMAKE_BUILD_TYPE=Release -DVCPKG_INSTALLED_DIR="$info/installed" -DVCPKG_TARGET_TRIPLET=t "${@:2}" 2>&1
}
if out="$(info_configure b1)"; then fail "build info: a component that is not in the list must stop the configure"; fi
out="$(echo "$out" | tr -s ' \n' ' ')"
[[ "$out" == *"not in the list: catch2."* ]] || fail "build info: the error names only catch2: $out"
pass "build info: a component that is not in the list stops the configure"
out="$(info_configure b2 -DNOT_SHIPPED=catch2)" || fail "build info: configure: $out"
file="$info/b2/demo-build-info.json"
[[ "$out" == *"RESOURCE demo demo_build_info PREFIX;/icl;FILES;$file"* ]] || fail "build info: the Qt resource: $out"
cmake --build "$info/b2" >/dev/null || fail "build info: build"
GITHUB_RUN_NUMBER=412 cmake --build "$info/b2" >/dev/null
python3 - "$file" "$info_commit" <<'PY' || fail "build info: contents"
import datetime, json, sys
with open(sys.argv[1], encoding="utf-8") as file:
    info = json.load(file)
expected = {"format": 1, "name": "Demo", "version": "1.2.3", "homepage": "https://example.org/demo", "licence": "GPL-3.0-or-later",
            "licence_text": "GPL text\n", "commit": sys.argv[2], "changed_files": False, "build_number": "412",
            "build_type": "Release", "qt": "6.12.0"}
assert {name: info[name] for name in expected} == expected, info
assert info["describe"] == sys.argv[2][:len(info["describe"])] and info["compiler"] and info["system"] and info["architecture"], info
datetime.datetime.fromisoformat(info["commit_date"])
qt, fmt = info["components"]
assert qt["name"] == "Qt" and qt["version"] == "6.12.0" and "LGPL" in qt["licence"] and "Copyright The Qt Company" in qt["text"]
assert fmt == {"name": "fmt", "version": "12.1.0", "licence": "MIT", "homepage": "https://example.org/fmt",
               "text": 'Copyright (c) "A; B" [x] \\ C\n\tline two\nend \u00a9\n'}, fmt
PY
pass "build info: commit, build, components and their licence text"
touch -d 2020-01-01 "$file"
GITHUB_RUN_NUMBER=412 cmake --build "$info/b2" >/dev/null
[ "$(date -r "$file" +%Y)" = 2020 ] || fail "build info: a build with no change must not write the file"
pass "build info: a build with no change does not write the file"
echo "int other;" >> "$info/main.cpp"
cmake --build "$info/b2" >/dev/null
grep -q '"changed_files" : true' "$file" || fail "build info: changed files"
info_git commit -q -a -m second
cmake --install "$info/b2" --prefix "$info/b2/i" >/dev/null
grep -q "^Commit: $info_commit\$" "$info/b2/i/share/doc/demo/SOURCE.txt" || fail "source info: the commit of the program"
pass "build info: changed files, and SOURCE.txt has the commit of the program"
rm -rf "$info/.git"
(unset GITHUB_SHA; GIT_CEILING_DIRECTORIES="$work" cmake --build "$info/b2" >/dev/null)
python3 - "$file" <<'PY' || fail "build info: no git"
import json, sys
info = json.load(open(sys.argv[1], encoding="utf-8"))
assert (info["commit"], info["commit_date"], info["changed_files"]) == ("unknown", "", None), info
PY
pass "build info: unknown commit without git"

mkdir -p "$work/noid" && cat > "$work/noid/CMakeLists.txt" <<CM
cmake_minimum_required(VERSION 3.25)
project(d VERSION 1.0 LANGUAGES CXX)
list(APPEND CMAKE_MODULE_PATH "$modules")
include(IclQtApp)
add_executable(app main.cpp)
icl_install_qt_app(app)
CM
echo 'int main() { return 0; }' > "$work/noid/main.cpp"
if cmake -S "$work/noid" -B "$work/noid-b" >/dev/null 2>&1; then fail "qt app: BUNDLE_IDENTIFIER is required"; fi
pass "qt app: BUNDLE_IDENTIFIER is required"
echo "all CMake module tests passed"
