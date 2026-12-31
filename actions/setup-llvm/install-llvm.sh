#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
#
# Taken from iclforge (.github/toolchain/03-llvm-toolchain.sh), which took it from the org-shared
# runner fleet repo iainchesworthlabs/ci-runners. The only change is that the version comes from
# the environment instead of a constant. Run by actions/setup-llvm with sudo on an Ubuntu runner.
# A distribution that does not carry the version yet (clang-23 on Ubuntu 26.04) is served by the
# apt.llvm.org path below.
#

LLVM_VERSION="${LLVM_VERSION:?LLVM_VERSION must name the LLVM major version}"

# apt.llvm.org dist codename for the FALLBACK path only (see below). Defaults to
# the running release; override with the env var if a base needs a different repo.
LLVM_REPO_CODENAME="${LLVM_REPO_CODENAME:-$(lsb_release -cs)}"

# Without these, a download that stalls on a mirror waits until the step is killed (seen twice on
# ubuntu-26.04 runners: 15 to 18 minutes in the first package, where the same step takes 16 s when it works).
cat > /etc/apt/apt.conf.d/80-icl-timeouts <<'APTCONF'
Acquire::http::Timeout "30";
Acquire::https::Timeout "30";
Acquire::Retries "3";
APTCONF

# apt-get update, then apt-get install of any packages named, in up to four
# attempts with a growing wait. Each attempt re-runs the update, so a retry reads a fresh
# index and may reach another mirror node: Ubuntu's mirrors fail a single attempt
# outright now and then (a pool 404 for a version the index names, or an index
# caught mid-sync), and apt's own Acquire::Retries treats a 404 as final. The
# workflows' own apt steps run the same loop inline. A function in each script
# rather than one shared file, because the fleet's Packer build uploads and runs
# each of these scripts on its own.
# Where the packages of a clean install are kept between runs (actions/setup-gcc and setup-llvm restore and save it
# as an Actions cache). Empty when the script runs outside those actions.
DEB_DIR="${ICL_DEB_CACHE:-}"
# apt stamps a downloaded file with the server's date, so "new" is decided by name, not by time.
DEB_BEFORE="$(mktemp)"
find /var/cache/apt/archives -maxdepth 1 -name '*.deb' -printf '%f\n' | sort > "$DEB_BEFORE"

# Install from the cached .deb files, with no apt-get update and no download of the toolchain. Any failure
# (no cache, a stale dependency) returns 1 and the caller takes the network path.
install_from_cache() {
    [ -n "$DEB_DIR" ] && compgen -G "$DEB_DIR/*.deb" >/dev/null || return 1
    echo "==> Installing from the package cache in $DEB_DIR"
    timeout 300 apt-get install -y --no-install-recommends "$DEB_DIR"/*.deb || {
        echo "::warning title=apt-get::the cached packages did not install; using the network"
        return 1
    }
}

# Keep the packages this script downloaded, for the next run. The action saves the directory only when .new exists.
# Called between the download and the install: apt in the Ubuntu container images deletes its archive directory after
# each install (/etc/apt/apt.conf.d/docker-clean), so afterwards there is nothing left to keep.
save_to_cache() {
    [ -n "$DEB_DIR" ] || return 0
    mkdir -p "$DEB_DIR"
    local deb
    while IFS= read -r deb; do
        cp -f "/var/cache/apt/archives/$deb" "$DEB_DIR"/
    done < <(find /var/cache/apt/archives -maxdepth 1 -name '*.deb' -printf '%f\n' | sort | comm -13 "$DEB_BEFORE" -)
    if compgen -G "$DEB_DIR/*.deb" >/dev/null; then touch "$DEB_DIR/.new"; fi
    chmod -R a+rX "$DEB_DIR"
}

apt_retry() {
    local attempt=1
    # The download is a step of its own with a time limit: a transfer that stalls on the mirror is
    # killed and tried again, which is safe before anything is unpacked. apt's own timeouts do not fire
    # for it. The install then reads only the local cache. A normal download of GCC takes under a minute.
    until timeout 180 apt-get update && { [ "$#" -eq 0 ] || {
        timeout 150 apt-get install -y --download-only --no-install-recommends "$@" &&
            save_to_cache &&
            apt-get install -y --no-install-recommends "$@"; }; }
    do
        echo "::warning title=apt-get::attempt $attempt of 4 failed"
        [ "$attempt" -lt 4 ] || return 1
        # 20, 60 and 120 s, plus up to 15 s of jitter so that the shards of one run do not retry together. The
        # runner image's own mirror (GitHub's, through apt-mirrors.txt) stays in use: switching to
        # archive.ubuntu.com made things worse on 10 November 2026 (Connection failed on all three attempts).
        sleep $(( (attempt == 1 ? 20 : attempt == 2 ? 60 : 120) + RANDOM % 15 ))
        attempt=$((attempt + 1))
    done
}

echo "==> Installing LLVM/Clang ${LLVM_VERSION} toolchain"

PACKAGES=(
    "clang-${LLVM_VERSION}"
    "clang-tidy-${LLVM_VERSION}"
    "lld-${LLVM_VERSION}"
    "libc++-${LLVM_VERSION}-dev"
    "libc++abi-${LLVM_VERSION}-dev"
    # ASan/UBSan's static runtime libs (libclang_rt.*.a) - without this package
    # any -fsanitize= link fails with "cannot find libclang_rt.*.a". Not needed
    # by a plain build, but every Linux LLVM leg shares this script, so it is
    # simplest to always have it rather than fork the install for the
    # sanitizer presets alone.
    "libclang-rt-${LLVM_VERSION}-dev"
    # llvm-symbolizer, which ASan/UBSan shell out to at runtime to turn
    # addresses back into file:line - without it a report is a stack of raw
    # addresses. It ships in llvm-${LLVM_VERSION}, not clang-${LLVM_VERSION}.
    "llvm-${LLVM_VERSION}"
    # clang-scan-deps, which CMake's Ninja generator shells out to for every
    # C++20/23 TU's P1689 module-dependency scan - not just files that
    # actually use `import`/`export`, any C++20+ source. Without it every
    # configure-time try_compile and every real compile fails with
    # "CMAKE_CXX_COMPILER_CLANG_SCAN_DEPS-NOTFOUND: not found", which reads as
    # a broken Qt6/Threads/ALSA detection (find_package's own try_compiles
    # fail the same way) rather than what it actually is - found for real
    # configuring config-linux-llvm-arm64 on a Raspberry Pi 4B (Debian 13
    # "Trixie"), where clang-scan-deps-19 turned out to live in
    # clang-tools-19, a package neither clang-${LLVM_VERSION} nor
    # llvm-${LLVM_VERSION} pulls in as a dependency. Added unconditionally
    # here rather than only for the arm64 legs: every Linux LLVM leg this
    # script serves configures the same way, so this is a real gap regardless
    # of which one happens to be exercising it on a given distro's package
    # split.
    "clang-tools-${LLVM_VERSION}"
)

# Ubuntu 26.04 LTS (resolute) and newer ship this exact set in the 'universe'
# component (clang-${LLVM_VERSION} = 1:22.1.2…, pool/universe/l/llvm-toolchain-22).
# Installing from the distribution archive means the build does NOT depend on
# apt.llvm.org, which has had sustained (~30 min) pool outages that used to block
# the whole template build. Ensure 'universe' is enabled — it already is on a
# stock Ubuntu Server install; this is an idempotent safety net for trimmed bases.
if [ "${ICL_PACKAGES_KEPT:-}" != true ] && ! install_from_cache; then
add-apt-repository -y universe >/dev/null 2>&1 || true
apt_retry

if apt-cache show "clang-${LLVM_VERSION}" >/dev/null 2>&1; then
    echo "==> Installing LLVM ${LLVM_VERSION} from the distribution archive (no apt.llvm.org)"
else
    # Fallback ONLY for bases whose archive predates LLVM ${LLVM_VERSION} (e.g. an
    # older LTS): pull from apt.llvm.org. This path keeps the historical hardening
    # — retries, a key fetch, and a per-version repo probe that auto-falls back to
    # the nearest LTS (noble) when the running codename has no LLVM repo — because
    # apt.llvm.org is the only source left when the distro doesn't carry clang.
    echo "==> Distro archive has no clang-${LLVM_VERSION}; falling back to apt.llvm.org"

    # Add the LLVM apt signing key (retry — apt.llvm.org is frequently flaky and a
    # single transient error here used to abort the whole build). The key is checked
    # against the fingerprint of the Debian LLVM packagers' key before apt trusts it:
    # the file holds exactly that primary key and no other, because signed-by trusts
    # every key in the keyring.
    LLVM_KEY_FINGERPRINT="6084F3CF814B57C1CF12EFD515CF4D18AF4F7421"
    llvm_key="$(mktemp)"
    curl -fsSL --retry 5 --retry-all-errors --retry-delay 3 --max-time 60 \
        https://apt.llvm.org/llvm-snapshot.gpg.key -o "$llvm_key"
    llvm_primaries="$(gpg --batch --quiet --show-keys --with-colons --fingerprint "$llvm_key" \
        | awk -F: '$1 == "pub" { want = 1; next } $1 == "sub" { want = 0; next } $1 == "fpr" && want { print $10; want = 0 }')"
    if [ "$llvm_primaries" != "$LLVM_KEY_FINGERPRINT" ]; then
        echo "ERROR: the key at apt.llvm.org is not the expected one."
        echo "  expected the single primary key $LLVM_KEY_FINGERPRINT"
        echo "  found    ${llvm_primaries:-nothing}"
        exit 1
    fi
    gpg --batch --yes --dearmor -o /usr/share/keyrings/llvm-archive-keyring.gpg "$llvm_key"
    rm -f "$llvm_key"

    # Probe the ACTUAL per-version repo, with retries. The bare /<codename>/ URL
    # returns 200 even for releases that have no LLVM repo (a false signal the old
    # check relied on), so probe the real dist Release file instead.
    repo_has_llvm() {
        curl -fsS --retry 5 --retry-all-errors --retry-delay 3 --max-time 30 --head \
            "https://apt.llvm.org/$1/dists/llvm-toolchain-$1-${LLVM_VERSION}/Release" \
            >/dev/null 2>&1
    }

    CODENAME="${LLVM_REPO_CODENAME}"
    if ! repo_has_llvm "$CODENAME"; then
        echo "WARNING: no LLVM ${LLVM_VERSION} repo for '${CODENAME}', falling back to 'noble'"
        CODENAME="noble"
        if ! repo_has_llvm "$CODENAME"; then
            echo "ERROR: no LLVM ${LLVM_VERSION} repo for '${CODENAME}' either; see https://apt.llvm.org/"
            exit 1
        fi
    fi

    echo "deb [signed-by=/usr/share/keyrings/llvm-archive-keyring.gpg] https://apt.llvm.org/${CODENAME}/ llvm-toolchain-${CODENAME}-${LLVM_VERSION} main" \
        > /etc/apt/sources.list.d/llvm.list

    # apt_retry rides out transient apt.llvm.org errors here and in the install
    # below; on the fleet's own images 01-base-packages.sh adds apt's
    # Acquire::Retries (/etc/apt/apt.conf.d/80-retries) on top.
    apt_retry
fi

apt_retry "${PACKAGES[@]}"
fi

# Set up alternatives, then --set each one explicitly. --install alone is not
# enough on a machine that already has an older pinned version selected: with
# every version registered at the same fixed priority, --install does not
# re-elect the newly-installed one, so a version bump would silently keep
# building with the old compiler (caught in practice by the drift guard
# below, which is exactly why it's there) - --set makes this script's
# LLVM_VERSION win outright, every run, regardless of what was selected before.
update-alternatives --install /usr/bin/clang clang "/usr/bin/clang-${LLVM_VERSION}" 100
update-alternatives --set clang "/usr/bin/clang-${LLVM_VERSION}"
update-alternatives --install /usr/bin/clang++ clang++ "/usr/bin/clang++-${LLVM_VERSION}" 100
update-alternatives --set clang++ "/usr/bin/clang++-${LLVM_VERSION}"
update-alternatives --install /usr/bin/clang-tidy clang-tidy "/usr/bin/clang-tidy-${LLVM_VERSION}" 100
update-alternatives --set clang-tidy "/usr/bin/clang-tidy-${LLVM_VERSION}"
update-alternatives --install /usr/bin/lld lld "/usr/bin/lld-${LLVM_VERSION}" 100
update-alternatives --set lld "/usr/bin/lld-${LLVM_VERSION}"
update-alternatives --install /usr/bin/llvm-symbolizer llvm-symbolizer "/usr/bin/llvm-symbolizer-${LLVM_VERSION}" 100
update-alternatives --set llvm-symbolizer "/usr/bin/llvm-symbolizer-${LLVM_VERSION}"

# (The output is captured first: a pipe into head, or into grep -q, under pipefail fails with
# SIGPIPE when clang is still writing after the line the reader wanted.)
clang_out="$(clang --version)"
clang_first="$(head -n 1 <<< "$clang_out")"
echo "==> Clang $clang_first installed"

# Guard against a silent major-version drift (e.g. the distro moving clang to 23).
grep -qE "version ${LLVM_VERSION}\." <<< "$clang_out" \
    || { echo "ERROR: clang is not version ${LLVM_VERSION}"; exit 1; }

# scripts/kept_packages.sh reads this in the next job of a self-hosted runner.
if [ "${ICL_PACKAGES_KEPT:-}" != true ] && [ -n "$DEB_DIR" ]; then
    { sha256sum < "$0"; printf '%s\n' "${PACKAGES[@]}"; } > "$DEB_DIR/.installed"
fi
