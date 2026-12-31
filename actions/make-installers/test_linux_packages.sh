#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Checks the .deb and the .rpm as a person meets them: each is installed in clean containers of the systems
# it is for, its programs start, and it is removed again.
#
#   test_linux_packages.sh <directory with one .deb and one .rpm> <icl-package.json> [directory with an earlier version]
#   test_linux_packages.sh --here <directory>      on the system that installs the package, as root
#
# The first form needs docker, dpkg-deb, rpm, cpio and python3, and runs the second form in each container.
# ICL_PACKAGE_IMAGES names the images.
set -euo pipefail

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

install_package() {
  if command -v apt-get > /dev/null; then
    apt-get install -y -qq --no-install-recommends "$1"/*.deb > /dev/null
  else
    dnf install -y -q --setopt=install_weak_deps=False --setopt=tsflags= "$1"/*.rpm
  fi
}

remove_package() { # <name> <a program>
  if command -v apt-get > /dev/null; then
    apt-get remove -y -qq "$1" > /dev/null
  else
    dnf remove -y -q "$1"
  fi
  if [ -e "/opt/$1" ] || [ -L "/usr/bin/$2" ]; then fail "the package left files behind"; fi
}

installed_version() {
  if command -v dpkg-query > /dev/null; then dpkg-query -W -f '${Version}' "$1"; else rpm -q --qf '%{VERSION}-%{RELEASE}' "$1"; fi
}

check_here() {
  local directory=$1 work program folder file missing code name new earlier different
  local -a windows commands
  # shellcheck source=/dev/null
  . "$directory/package.env" # name, windows, commands
  local root=/opt/$name
  work=$(mktemp -d)

  if command -v apt-get > /dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    # A container image leaves out /usr/share/doc, where the licence texts are.
    rm -f /etc/dpkg/dpkg.cfg.d/excludes
    apt-get update -qq
    # Mesa: a computer with a display has an OpenGL driver, and a container has none.
    apt-get install -y -qq --no-install-recommends desktop-file-utils libgl1-mesa-dri xauth xvfb > /dev/null
  else
    dnf install -y -q --setopt=install_weak_deps=False desktop-file-utils findutils mesa-dri-drivers xorg-x11-server-Xvfb xauth
  fi
  install_package "$directory"

  for program in "${windows[@]}" "${commands[@]}"; do
    [ "$(readlink -f "$(command -v "$program")")" = "$root/bin/$program" ] || fail "$program is not on the PATH"
  done

  # A library that the system does not have is a package that the list of dependencies does not have. The other
  # plug-ins, and EGLFS for a computer with no desktop, are optional, and Qt continues without them.
  missing=""
  for folder in bin lib plugins/platforms plugins/xcbglintegrations plugins/imageformats plugins/iconengines \
    plugins/multimedia plugins/texttospeech plugins/wayland-graphics-integration-client; do
    [ -d "$root/$folder" ] || continue
    while IFS= read -r file; do
      missing+=$(ldd "$file" 2>&1 | sed -n "s|not found.*|(${file#"$root"/})|p" || true)
    done < <(find "$root/$folder" -type f ! -name 'libQt6EglF*' \( -perm -u+x -o -name '*.so*' \))
  done
  [ -z "$missing" ] || fail "the system does not have: $missing"

  export XDG_RUNTIME_DIR=$work HOME=$work QT_QPA_PLATFORM=xcb
  for program in "${windows[@]}"; do
    code=0
    timeout --kill-after=5 10 xvfb-run -a -s "-screen 0 1280x800x24" "$program" > "$work/log" 2>&1 || code=$?
    if [ "$code" -ne 124 ]; then
      cat "$work/log"
      fail "$program stopped by itself with the code $code"
    fi
    desktop-file-validate "/usr/share/applications/$program.desktop"
    find /usr/share/icons/hicolor -name "$program.*" | grep -q . || fail "the icon of $program is missing"
  done
  [ -s "/usr/share/doc/$name/copyright" ] || fail "the copyright file is missing"
  find "$root/share/doc" -name LICENSE | grep -q . || fail "the licence text is missing"

  new=$(installed_version "$name")
  find "$root" | sort > "$work/new"
  remove_package "$name" "${windows[0]}"
  echo "installed, started and removed"

  if [ -d "$directory/previous" ]; then
    install_package "$directory/previous"
    earlier=$(installed_version "$name")
    [ "$earlier" != "$new" ] || fail "the earlier package is also version $new"
    install_package "$directory"
    [ "$(installed_version "$name")" = "$new" ] || fail "the upgrade from $earlier did not install $new"
    find "$root" | sort > "$work/upgraded"
    # Not `diff`, which the container of Fedora does not have
    different=$(comm -3 "$work/new" "$work/upgraded")
    [ -z "$different" ] || fail "the upgrade and a new install have different files: $different"
    remove_package "$name" "${windows[0]}"
    echo "upgraded from $earlier to $new"
  fi
}

if [ "${1:-}" = "--here" ]; then
  check_here "${2:?usage: test_linux_packages.sh --here <directory>}"
  exit 0
fi

usage="usage: test_linux_packages.sh <directory> <icl-package.json> [directory with an earlier version]"
directory=$(cd "${1:?$usage}" && pwd)
package=${2:?$usage}
previous=${3:-}
shopt -s nullglob
debs=("$directory"/*.deb)
rpms=("$directory"/*.rpm)
if [ "${#debs[@]}" -ne 1 ] || [ "${#rpms[@]}" -ne 1 ]; then fail "$directory does not hold one .deb and one .rpm"; fi
for file in "${debs[@]}" "${rpms[@]}"; do
  # GitHub changes other characters in the name of a release file, and SHA512SUMS would then name no file.
  [[ ${file##*/} =~ ^[A-Za-z0-9._-]+$ ]] || fail "GitHub changes the name ${file##*/}"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/deb" "$work/rpm" "$work/packages"
python3 -I - "$package" > "$work/packages/package.env" << 'PY'
import json, shlex, sys
package = json.load(open(sys.argv[1], encoding="utf-8"))
print("name=" + shlex.quote(package["name"]))
print("version=" + shlex.quote(package["version"]))
print("windows=(" + " ".join(shlex.quote(w["program"]) for w in package["windows"]) + ")")
print("commands=(" + " ".join(map(shlex.quote, package["commands"])) + ")")
PY
# shellcheck source=/dev/null
version=$(. "$work/packages/package.env" && echo "$version")
base=${version%%-*}
want_deb="$base-1"
want_rpm="$base-1"
if [ "$base" != "$version" ]; then
  want_deb="$base~${version#*-}-1"
  want_rpm="$base-0.${version#*-}"
fi
got_deb=$(dpkg-deb --field "${debs[0]}" Version)
got_rpm=$(rpm -qp --qf '%{VERSION}-%{RELEASE}' "${rpms[0]}")
[ "$got_deb" = "$want_deb" ] || fail "the .deb is version $got_deb, not $want_deb"
[ "$got_rpm" = "$want_rpm" ] || fail "the .rpm is version $got_rpm, not $want_rpm"

dpkg-deb -x "${debs[0]}" "$work/deb"
(cd "$work/rpm" && rpm2cpio "${rpms[0]}" | cpio --quiet -idm)
diff -r --no-dereference "$work/deb" "$work/rpm" || fail "the .deb and the .rpm hold different files"
[ "$(cd "$work/deb" && echo *)" = "opt usr" ] || fail "the package has files outside /opt and /usr"
cp "${debs[0]}" "${rpms[0]}" "$work/packages/"
cp "${BASH_SOURCE[0]}" "$work/packages/check.sh"
if [ -n "$previous" ]; then
  mkdir "$work/packages/previous"
  cp "$previous"/*.deb "$previous"/*.rpm "$work/packages/previous/"
fi
chmod -R a+rX "$work"

read -ra images <<< "${ICL_PACKAGE_IMAGES:-ubuntu:24.04 debian:13 ubuntu:26.04 fedora:44}"
for image in "${images[@]}"; do
  echo "== $image"
  docker run --rm -v "$work/packages:/packages:ro" "$image" bash /packages/check.sh --here /packages
done
echo "The .deb and the .rpm install, start and remove cleanly."
