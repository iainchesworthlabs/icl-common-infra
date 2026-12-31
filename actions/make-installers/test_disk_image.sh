#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# test_disk_image.sh <file.dmg> <icl-package.json>
# Copies each bundle from the disk image, as a person does, and starts it. Each bundle must have an icon.
set -euo pipefail
fail() {
  echo "FAIL: $*" >&2
  exit 1
}
image=${1:?usage: test_disk_image.sh <file.dmg> <icl-package.json>}
package=${2:?usage: test_disk_image.sh <file.dmg> <icl-package.json>}
work=$(mktemp -d)
mount=$work/image
mkdir "$mount" "$work/Applications"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$image" > /dev/null
trap 'hdiutil detach "$mount" -force > /dev/null 2>&1 || true; rm -rf "$work"' EXIT
[ -L "$mount/Applications" ] || fail "the disk image has no link to Applications"
python3 -I -c 'import json, sys; print("\n".join(w["program"] for w in json.load(open(sys.argv[1]))["windows"]))' "$package" > "$work/windows"
while IFS= read -r program; do
  app="$work/Applications/$program.app"
  ditto "$mount/$program.app" "$app"
  # A Mac with Apple silicon starts no program without a signature. An ad hoc signature is sufficient here.
  codesign --verify --deep --strict "$app" || fail "the signature of $program.app is not valid"
  icon=$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist" 2> /dev/null || true)
  [ -n "$icon" ] || fail "$program.app has no icon"
  [ -s "$app/Contents/Resources/${icon%.icns}.icns" ] || fail "$program.app does not contain its icon $icon"
  env -i HOME="$work" PATH=/usr/bin:/bin TMPDIR="$work" "$app/Contents/MacOS/$program" > "$work/log" 2>&1 < /dev/null &
  pid=$!
  sleep 8
  if ! kill -0 "$pid" 2> /dev/null; then
    cat "$work/log"
    fail "$program stopped by itself"
  fi
  kill "$pid"
  wait "$pid" 2> /dev/null || true
  echo "$program.app started from the disk image"
done < "$work/windows"
