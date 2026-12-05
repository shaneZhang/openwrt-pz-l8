#!/usr/bin/env bash
# Build script for CMCC PZ-L8 OpenWrt firmware
#
# Shared by both local and CI builds:
#   - Local:  run directly with ./build.sh
#   - CI:     called by .github/workflows/build.yml (uses -k for pre-checked-out tree)
#
# Prerequisites:
#   - Linux (Debian/Ubuntu, Fedora, Arch) or macOS
#   - Windows: use WSL2
#   - ~25 GB free disk space
#   - 4 GB RAM minimum (8 GB recommended)
#   - Internet connection
#
# Usage:
#   ./build.sh                    # build all auto-discovered variants
#   ./build.sh router             # build only router variant
#   ./build.sh ap                 # build only ap variant
#   ./build.sh -c                 # build with ccache (default)
#   ./build.sh -c off             # build without ccache
#   ./build.sh -j 4               # use 4 parallel jobs (default: nproc)
#   ./build.sh -k /path/to/openwrt # reuse existing OpenWrt source tree
#   ./build.sh -h                 # show help
#
# Artifacts are placed in: artifacts/<variant>/

set -euo pipefail

# ── Locate project root ─────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"

# ── Configuration (must match .github/workflows/build.yml) ──────────────
TARGET="qualcommax"
SUBTARGET="ipq50xx"

# Auto-discover variants: scan variants/*/build.config
# Directory name = variant name. No hardcoded list needed.
DEFAULT_VARIANTS=""
for _d in "$PROJECT_ROOT/variants"/*/; do
    _v="$(basename "$_d")"
    [ -f "$_d/build.config" ] && DEFAULT_VARIANTS="$DEFAULT_VARIANTS $_v"
done
DEFAULT_VARIANTS="${DEFAULT_VARIANTS# }"
if [ -z "$DEFAULT_VARIANTS" ]; then
    echo "::error::No variants found. Create variants/<name>/build.config files."
    exit 1
fi

PR_21495_BASE_SHA="ed2a36afae03b62de7b9a09b2e3eb62c5eae31bb"
PR_21495_SHA="bb1d6cf5472bf0a5e4ebe5f20bc03011122a5734"
BDF_COMMIT="f7ad5fee1924efdb5d8b2d1bf95bd3867d22e701"
OPENWRT_REPO="https://github.com/openwrt/openwrt.git"
OPENWRT_BRANCH="main"
OPENWRT_SHA="24c13d794c810e14b52bd6e9720a1f512b5e5f23"
PACKAGES_FEED_SHA="a9f0e9fae4c33094a51a190ff06f6ea26acfbd92"
LUCI_FEED_SHA="25b3d5b9908687dceabe7804b4003ce345323ced"
ROUTING_FEED_SHA="c7872431105f69894201dc522b7560e47d1e8ba9"
PASSWALL_FEED_SHA="3e3cf508b51f190397799b858dd7e0b008972d9c"
PASSWALL_PACKAGES_FEED_SHA="9d391e568d61c43be683b747b9ede811a61fc315"

# ── Defaults ─────────────────────────────────────────────────────────────
VARIANTS="${DEFAULT_VARIANTS}"
JOBS="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
USE_CCACHE="on"
OPENWRT_DIR=""

# ── Parse arguments ─────────────────────────────────────────────────────
usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS] [VARIANT...]

Build OpenWrt firmware for CMCC PZ-L8 locally.

Variants (auto-discovered from variants/*/build.config):
  router    Router mode (full-featured: NAT, firewall, PPPoE)
  ap        AP mode (mesh, minimal footprint)

Options:
  -c on|off      Enable/disable ccache (default: on)
  -j N           Number of parallel build jobs (default: $(nproc 2>/dev/null || nproc))
  -k PATH        Path to existing OpenWrt source tree (skip clone)
  -h             Show this help

Examples:
  $(basename "$0")                       # build router then ap
  $(basename "$0") router                 # build only router
  $(basename "$0") -j 2 ap               # build ap with 2 jobs
  $(basename "$0") -k ~/openwrt router    # reuse existing OpenWrt tree
EOF
    exit 0
}

while getopts "c:j:k:h" opt; do
    case "$opt" in
        c) USE_CCACHE="$OPTARG" ;;
        j) JOBS="$OPTARG" ;;
        k) OPENWRT_DIR="$OPTARG" ;;
        h) usage ;;
        *) usage ;;
    esac
done
shift $((OPTIND - 1))

if [ $# -gt 0 ]; then
    VARIANTS="$*"
fi

# ── OS detection and dependency installation ──────────────────────────────
detect_os() {
    case "$(uname -s)" in
        Linux)
            if [ -f /etc/debian_version ] || [ -f /etc/ubuntu-release ]; then
                echo "debian"
            elif [ -f /etc/fedora-release ]; then
                echo "fedora"
            elif [ -f /etc/arch-release ]; then
                echo "arch"
            elif [ -f /etc/alpine-release ]; then
                echo "alpine"
            else
                echo "linux-unknown"
            fi
            ;;
        Darwin)
            echo "macos"
            ;;
        MINGW*|MSYS*|CYGWIN*)
            echo "windows"
            ;;
        *)
            echo "unknown"
            ;;
    esac
}

install_deps_debian() {
    echo "=== Installing dependencies (Debian/Ubuntu) ==="
    sudo apt-get update
    sudo apt-get install -y \
        build-essential clang flex bison g++ gawk \
        gcc-multilib g++-multilib gettext git \
        libncurses-dev libssl-dev python3-distutils \
        python3-setuptools python3-dev rsync swig unzip \
        zlib1g-dev file wget curl jq device-tree-compiler \
        ccache libelf-dev libdw-dev libiberty-dev zstd
}

install_deps_fedora() {
    echo "=== Installing dependencies (Fedora) ==="
    sudo dnf install -y \
        gcc gcc-c++ clang flex bison gawk git \
        gettext ncurses-devel openssl-devel python3 \
        python3-pip python3-setuptools rsync swig unzip \
        zlib-devel file wget curl jq dtc ccache \
        elfutils-devel binutils zstd
}

install_deps_arch() {
    echo "=== Installing dependencies (Arch Linux) ==="
    sudo pacman -Sy --noconfirm --needed \
        gcc clang flex bison gawk git gettext \
        ncurses openssl python python-pip python-setuptools \
        rsync swig unzip zlib file wget curl jq dtc \
        ccache libelf zstd
}

install_deps_alpine() {
    echo "=== Installing dependencies (Alpine Linux) ==="
    sudo apk add \
        build-base clang flex bison g++ gawk git gettext \
        ncurses-dev openssl-dev python3 python3-dev py3-pip \
        rsync swig unzip zlib-dev file wget curl jq dtc \
        ccache libelf-dev zstd
}

install_deps_macos() {
    echo "=== Checking Homebrew dependencies (macOS) ==="
    if ! command -v brew &>/dev/null; then
        echo "::error::Homebrew is required. Install from https://brew.sh"
        exit 1
    fi
    brew install --quiet gcc llvm flex bison gawk gnu-sed \
        gettext ncurses openssl python3 rsync swig unzip \
        zlib file wget curl dtc ccache zstd jq 2>/dev/null || true
    echo "NOTE: Xcode Command Line Tools may also be needed:"
    echo "  xcode-select --install"
}

install_deps() {
    OS="$(detect_os)"
    case "$OS" in
        debian)       install_deps_debian ;;
        fedora)       install_deps_fedora ;;
        arch)         install_deps_arch ;;
        alpine)       install_deps_alpine ;;
        macos)        install_deps_macos ;;
        windows)
            echo "::error::Native Windows is not supported. Please use WSL2."
            exit 1
            ;;
        *)
            echo "::warning::Unsupported OS '$(uname -s)'. Install dependencies manually."
            echo "See: https://openwrt.org/docs/guide-developer/build-system/install-buildsystem"
            return
            ;;
    esac
}

# ── Main build logic ─────────────────────────────────────────────────────

check_disk_space() {
    local avail_gb
    case "$(uname -s)" in
        Darwin) avail_gb="$(df -g / | awk 'NR==2{print $4}')" ;;
        *)      avail_gb="$(df -BG / | awk 'NR==2{print $4; exit}')" ;;
    esac
    avail_gb="${avail_gb%G*}"
    if [ "${avail_gb:-0}" -lt 25 ]; then
        echo "::warning::Less than 25 GB free disk space (${avail_gb} GB available)."
        echo "         Build may fail. Consider freeing disk space."
    fi
}

show_info() {
    echo ""
    echo "=== Build Configuration ==="
    echo "  Variants:      $VARIANTS"
    echo "  Jobs:          $JOBS"
    echo "  ccache:        $USE_CCACHE"
    echo "  OpenWrt dir:   ${OPENWRT_DIR:-(will clone)}"
    echo "  Project root:  $PROJECT_ROOT"
    echo ""
    echo "=== System Info ==="
    echo "  OS:            $(uname -srm 2>/dev/null || uname -s)"
    echo "  Disk available:$(df -h / | awk 'NR==2{print " "$4}')"
    case "$(uname -s)" in
        Darwin) echo "  Memory:$(sysctl -n hw.memsize 2>/dev/null | awk '{printf " %.0f GB", $1/1024/1024/1024}')" ;;
        *)      echo "  Memory:$(free -h | awk '/^Mem:/{print " "$2" total, "$7" available}')" ;;
    esac
    echo ""
}

setup_ccache() {
    if [ "$USE_CCACHE" != "on" ]; then
        echo "=== ccache disabled ==="
        export CCACHE_DISABLE=1
        return
    fi
    echo "=== Configuring ccache ==="
    # Configure the system ccache (used by build.sh for stats).
    # OpenWrt's own ccache (staging_dir/host/bin/ccache) reads the same
    # config file (~/.config/ccache/ccache.conf), so max_size and compression
    # settings apply to both. The cache_dir setting here only affects system
    # ccache; OpenWrt overrides it via CCACHE_DIR env var (set in rules.mk:354
    # to $(TOPDIR)/.ccache = openwrt/.ccache), which is what actions/cache
    # caches (see .github/workflows/build.yml "Cache ccache" step).
    ccache --set-config=max_size=10G
    ccache --set-config=compression=true
    ccache -z

    # Show effective CCACHE_DIR for debugging
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        echo "CI: ccache cache_dir will be openwrt/.ccache (set by OpenWrt rules.mk)"
        echo "CI: actions/cache caches openwrt/.ccache path"
    fi
}

prepare_openwrt() {
    if [ -n "$OPENWRT_DIR" ]; then
        if [ ! -d "$OPENWRT_DIR/.git" ]; then
            echo "::error::$OPENWRT_DIR is not a git repository"
            exit 1
        fi
        echo "=== Using existing OpenWrt tree: $OPENWRT_DIR ==="
        cd "$OPENWRT_DIR"
    else
        echo "=== Cloning OpenWrt ==="
        cd "$PROJECT_ROOT"
        # Preserve caches across openwrt clone. prepare_openwrt does 'rm -rf
        # openwrt' below, which would delete these caches. We back them up to
        # a private temporary directory and restore after clone.
        # - openwrt/dl: source tarballs (actions/cache "Cache dl")
        # - openwrt/.ccache: compiler cache (actions/cache "Cache ccache",
        #   CCACHE_DIR is set to $(TOPDIR)/.ccache by OpenWrt rules.mk:354)
        # - openwrt/staging_dir/host + openwrt/build_dir/host: host tools
        #   binaries, source, and stamp files (actions/cache "Cache host tools").
        #   Both are needed together: _installed stamp (in staging_dir) depends
        #   on _built stamp (in build_dir). Without build_dir stamps, make
        #   re-runs prepare→configure→compile→install from scratch.
        # - staging_dir/toolchain-* + build_dir/toolchain-*: installed target
        #   compiler and its matching build stamps.
        CACHE_BACKUP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/openwrt-cache-backup.XXXXXX")"
        [ -d openwrt/dl ] && mv openwrt/dl "$CACHE_BACKUP_DIR/dl"
        [ -d openwrt/.ccache ] && mv openwrt/.ccache "$CACHE_BACKUP_DIR/ccache"
        [ -d openwrt/staging_dir/host ] && mv openwrt/staging_dir/host "$CACHE_BACKUP_DIR/staging-host"
        [ -d openwrt/build_dir/host ] && mv openwrt/build_dir/host "$CACHE_BACKUP_DIR/build-host"
        if compgen -G 'openwrt/staging_dir/toolchain-*' >/dev/null; then
            mkdir -p "$CACHE_BACKUP_DIR/staging-toolchains"
            mv openwrt/staging_dir/toolchain-* "$CACHE_BACKUP_DIR/staging-toolchains/"
        fi
        if compgen -G 'openwrt/build_dir/toolchain-*' >/dev/null; then
            mkdir -p "$CACHE_BACKUP_DIR/build-toolchains"
            mv openwrt/build_dir/toolchain-* "$CACHE_BACKUP_DIR/build-toolchains/"
        fi
        rm -rf openwrt
        # Full clone (no --depth) so merge-base works for three-dot PR diff
        git clone -b "$OPENWRT_BRANCH" "$OPENWRT_REPO" openwrt
        [ -d "$CACHE_BACKUP_DIR/dl" ] && mv "$CACHE_BACKUP_DIR/dl" openwrt/dl
        [ -d "$CACHE_BACKUP_DIR/ccache" ] && mv "$CACHE_BACKUP_DIR/ccache" openwrt/.ccache
        [ -d "$CACHE_BACKUP_DIR/staging-host" ] && mkdir -p openwrt/staging_dir && mv "$CACHE_BACKUP_DIR/staging-host" openwrt/staging_dir/host
        [ -d "$CACHE_BACKUP_DIR/build-host" ] && mkdir -p openwrt/build_dir && mv "$CACHE_BACKUP_DIR/build-host" openwrt/build_dir/host
        [ -d "$CACHE_BACKUP_DIR/staging-toolchains" ] && mkdir -p openwrt/staging_dir && mv "$CACHE_BACKUP_DIR/staging-toolchains"/* openwrt/staging_dir/
        [ -d "$CACHE_BACKUP_DIR/build-toolchains" ] && mkdir -p openwrt/build_dir && mv "$CACHE_BACKUP_DIR/build-toolchains"/* openwrt/build_dir/
        rm -rf "$CACHE_BACKUP_DIR"
        cd openwrt
        OPENWRT_DIR="$(pwd)"
    fi

    # Pin to a specific OpenWrt commit
    echo "=== Pinning OpenWrt to $OPENWRT_SHA ==="
    git fetch origin "$OPENWRT_SHA"
    git checkout "$OPENWRT_SHA"

    # Normalize mtime of tools/ and toolchain/ to make find_md5 hashes deterministic.
    # OpenWrt's host-build.mk uses find_md5 (which includes file mtime via
    # printf '%T@') to compute .prepared stamp filenames. After git clone +
    # checkout, all files have current mtime → hash differs from cached
    # build_dir/host stamps → stamps not recognized → tools recompiled from
    # scratch (~17 min wasted).
    # Setting mtime to a fixed date makes the hash deterministic across builds,
    # so cached stamps are recognized and tools/compile is skipped.
    # Only touch build-system inputs (not the entire tree) to avoid side effects on other
    # build components.
    find tools toolchain -type f -exec touch -d '2020-01-01 00:00:00' {} +
}

merge_pr_21495() {
    echo ""
    echo "=== Applying PR #21495 (ath11k smallbuffers + PZ-L8 WiFi) ==="

    # Fetch both immutable ends of the PR series. Pinning the base avoids
    # deriving the patch from the moving origin/main branch.
    git fetch origin "$PR_21495_BASE_SHA" "$PR_21495_SHA" || {
        echo "::error::Failed to fetch PR range $PR_21495_BASE_SHA..$PR_21495_SHA"
        exit 1
    }

    # Extract the exact pinned PR series instead of diffing against origin/main.
    # A three-dot diff against a moving branch can silently change over time.
    #
    # Exclude the ath11k caldata hotplug script from PR apply. PR #21495 adds
    # cmcc,pz-l8 entries to it but in a "bare" form (caldata_extract only,
    # no MAC patch). We apply our own caldata patch (patches/openwrt/001-pz-l8-caldata.patch)
    # afterwards which inserts cmcc,pz-l8 case blocks with full MAC patch.
    # This decouples our caldata handling from PR's writing style.
    if ! git diff "$PR_21495_BASE_SHA" "$PR_21495_SHA" \
            | git apply --3way \
                --exclude='target/linux/qualcommax/ipq50xx/base-files/etc/hotplug.d/firmware/11-ath11k-caldata'; then
        echo "::warning::git apply encountered conflicts."
        # Find all .rej files
        REJ_FILES=$(git ls-files --others --exclude-standard "*.rej" 2>/dev/null)
        if [ -z "$REJ_FILES" ]; then
            REJ_FILES=$(find . -name "*.rej" -not -path "./.git/*" 2>/dev/null)
        fi
        if [ -n "$REJ_FILES" ]; then
            echo "::error::PR apply conflicts detected:$REJ_FILES"
            echo "Please check if OPENWRT_SHA or PR_21495_SHA needs updating."
            exit 1
        fi
        # No .rej files - check if there are actual changes
        if ! git diff --quiet; then
            echo "::error::Conflict detected but no .rej files. Manual intervention needed."
            exit 1
        fi
        echo "No actual changes detected, continuing."
    fi

    echo "=== PR #21495 patches applied ==="
}

apply_openwrt_patches() {
    echo ""
    echo "=== Applying OpenWrt patches ==="
    # Patches in patches/openwrt/ modify base-files, hotplug scripts, or other
    # non-kernel files in the OpenWrt tree. Applied via 'git apply'.
    # Adding a new openwrt patch: just drop a .patch file in patches/openwrt/,
    # no build.sh changes needed.
    for patch in "$PROJECT_ROOT"/patches/openwrt/*.patch; do
        [ -f "$patch" ] || continue
        echo "--- Applying $(basename "$patch") ---"
        if ! git apply "$patch"; then
            echo "::error::Patch $(basename "$patch") failed to apply."
            echo "This usually means OpenWrt main's file structure changed."
            echo "Regenerate $patch against the new file:"
            echo "  1. Edit the target file in OpenWrt tree"
            echo "  2. git diff -- <file> > $patch"
            exit 1
        fi
    done

    # Sanity check: verify cmcc,pz-l8 has the MAC patch (not just caldata_extract)
    CALDATA=target/linux/qualcommax/ipq50xx/base-files/etc/hotplug.d/firmware/11-ath11k-caldata
    if [ "$(grep -c 'ath11k_patch_mac.*label_mac' "$CALDATA")" -lt 2 ]; then
        echo "::error::Caldata patch applied but MAC patch missing or incomplete."
        echo "Expected 2 ath11k_patch_mac calls (2.4GHz + 5GHz), found $(grep -c 'ath11k_patch_mac.*label_mac' "$CALDATA")."
        exit 1
    fi
    echo "=== OpenWrt patches applied ==="
}

apply_kernel_patches() {
    echo ""
    echo "=== Installing kernel patches ==="
    # Patches in patches/kernel/ are copied to OpenWrt's kernel patch directory,
    # where OpenWrt's quilt system applies them during kernel preparation.
    # These patches modify kernel source code and affect compilation.
    # Adding a new kernel patch: just drop a .patch file in patches/kernel/,
    # no build.sh changes needed.
    PATCH_DIR=target/linux/generic/backport-6.12
    mkdir -p "$PATCH_DIR"
    for patch in "$PROJECT_ROOT"/patches/kernel/*.patch; do
        [ -f "$patch" ] || continue
        echo "--- Installing $(basename "$patch") ---"
        cp "$patch" "$PATCH_DIR/$(basename "$patch")"
    done
    echo "=== Kernel patches installed ==="
}

download_bdf_files() {
    echo ""
    echo "=== Downloading BDF files for PZ-L8 WiFi ==="
    mkdir -p files/lib/firmware/ath11k/IPQ5018/hw1.0
    mkdir -p files/lib/firmware/ath11k/QCN6122/hw1.0

    curl --fail --location --retry 5 --retry-delay 5 --retry-connrefused \
        -o files/lib/firmware/ath11k/IPQ5018/hw1.0/board-2.bin \
        "https://github.com/openwrt/firmware_qca-wireless/raw/${BDF_COMMIT}/board-cmcc_pz-l8.ipq5018"
    curl --fail --location --retry 5 --retry-delay 5 --retry-connrefused \
        -o files/lib/firmware/ath11k/QCN6122/hw1.0/board-2.bin \
        "https://github.com/openwrt/firmware_qca-wireless/raw/${BDF_COMMIT}/board-cmcc_pz-l8.qcn6122"

    verify_sha256 files/lib/firmware/ath11k/IPQ5018/hw1.0/board-2.bin 0e9f2cd9fafbd3acde3422b20a3df87c4ad51ca113789a92ab6075651bc46155
    verify_sha256 files/lib/firmware/ath11k/QCN6122/hw1.0/board-2.bin 40e1d6fff8844d22a0d471dff4fe24144a709e40eac485e7fc55f8279c304b75

    echo "=== BDF files ==="
    ls -la files/lib/firmware/ath11k/IPQ5018/hw1.0/
    ls -la files/lib/firmware/ath11k/QCN6122/hw1.0/
}

verify_sha256() {
    local file="$1" expected="$2" actual
    if command -v sha256sum >/dev/null 2>&1; then
        actual="$(sha256sum "$file" | awk '{print $1}')"
    else
        actual="$(shasum -a 256 "$file" | awk '{print $1}')"
    fi
    if [ "$actual" != "$expected" ]; then
        echo "::error::SHA-256 mismatch for $file"
        return 1
    fi
}

configure_feeds() {
    # Keep the feed set deterministic and limited to packages used by these
    # firmware variants. The default telephony/video feeds are not needed and
    # currently contain unresolved host/source dependencies that only add
    # warnings and failure surface to this build.
    cat > feeds.conf <<EOF
src-git packages https://git.openwrt.org/feed/packages.git^$PACKAGES_FEED_SHA
src-git luci https://git.openwrt.org/project/luci.git^$LUCI_FEED_SHA
src-git routing https://git.openwrt.org/feed/routing.git^$ROUTING_FEED_SHA
src-git passwall https://github.com/Openwrt-Passwall/openwrt-passwall.git^$PASSWALL_FEED_SHA
src-git passwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git^$PASSWALL_PACKAGES_FEED_SHA
EOF
}

install_configured_feed_packages() {
    local package required_package
    local -a packages=() proxy_packages=()

    # These proxy cores are selected directly so the selective installer does
    # not have to infer packages from PassWall's conditional Kconfig options.
    # Both names also exist in the standard packages feed, so install them from
    # the pinned PassWall packages feed explicitly to avoid provider ambiguity.
    for required_package in xray-core sing-box; do
        if grep -hFqx "CONFIG_PACKAGE_${required_package}=y" \
                "$PROJECT_ROOT"/variants/*/build.config; then
            if ! grep -Fqx "Package: $required_package" feeds/passwall_packages.index; then
                echo "::error::Selected proxy package '$required_package' is missing from the pinned PassWall packages feed"
                return 1
            fi
            proxy_packages+=("$required_package")
        fi
    done

    if [ "${#proxy_packages[@]}" -gt 0 ]; then
        ./scripts/feeds install -p passwall_packages "${proxy_packages[@]}"
    fi

    # Install only feed packages explicitly selected by a variant. The feeds
    # tool recursively installs their package/build dependencies. Installing
    # every package from every feed exposes this build to unrelated broken
    # metadata and creates thousands of unnecessary package symlinks.
    while IFS= read -r package; do
        case "$package" in
            xray-core|sing-box) continue ;;
        esac
        if grep -hFqx "Package: $package" feeds/*.index; then
            packages+=("$package")
        fi
    done < <(
        sed -n 's/^CONFIG_PACKAGE_\([^=]*\)=y$/\1/p' \
            "$PROJECT_ROOT"/variants/*/build.config | LC_ALL=C sort -u
    )

    if [ "${#packages[@]}" -gt 0 ]; then
        ./scripts/feeds install "${packages[@]}"
    fi
}

update_feeds() {
    echo ""
    echo "=== Updating feeds ==="
    configure_feeds
    ./scripts/feeds update -a
    local feed_patch
    for feed_patch in "$PROJECT_ROOT"/patches/passwall_packages/*.patch; do
        [ -f "$feed_patch" ] || continue
        echo "--- Applying passwall package patch $(basename "$feed_patch") ---"
        if ! git -C feeds/passwall_packages apply "$feed_patch"; then
            echo "::error::Passwall package patch $(basename "$feed_patch") failed to apply."
            return 1
        fi
    done
    install_configured_feed_packages
}

verify_resolved_variant_config() {
    local variant="$1" symbol
    local -a proxy_symbols=(
        CONFIG_PACKAGE_luci-app-passwall
        CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Xray
        CONFIG_PACKAGE_luci-app-passwall_INCLUDE_SingBox
        CONFIG_PACKAGE_xray-core
        CONFIG_PACKAGE_sing-box
    )

    if [ "$variant" = "router" ]; then
        for symbol in "${proxy_symbols[@]}"; do
            if ! grep -Fqx "$symbol=y" .config; then
                echo "::error::Resolved router config is missing $symbol=y"
                return 1
            fi
        done
    elif [ "$variant" = "ap" ]; then
        for symbol in "${proxy_symbols[@]}"; do
            if grep -Fqx "$symbol=y" .config; then
                echo "::error::Resolved AP config unexpectedly enables $symbol=y"
                return 1
            fi
        done
    fi
}

find_target_manifest() {
    local variant="$1" output_dir manifest candidate
    local -a manifests=()
    output_dir="bin/targets/${TARGET}/${SUBTARGET}"

    for candidate in "$output_dir"/openwrt-"$TARGET"-"$SUBTARGET"-*.manifest; do
        [ -f "$candidate" ] && manifests+=("$candidate")
    done

    if [ "${#manifests[@]}" -eq 0 ]; then
        echo "::error::Missing target package manifest for $variant: $output_dir/openwrt-$TARGET-$SUBTARGET-*.manifest" >&2
        return 1
    fi
    if [ "${#manifests[@]}" -ne 1 ]; then
        echo "::error::Expected one target package manifest for $variant, found ${#manifests[@]}" >&2
        return 1
    fi
    manifest="${manifests[0]}"
    printf '%s\n' "$manifest"
}

manifest_has_package() {
    local manifest="$1" package="$2"
    grep -Eq "^${package}([[:space:]]|$)" "$manifest"
}

verify_staged_binary() {
    local binary="$1" path
    for path in build_dir/target-*/root-"$TARGET"/usr/bin/"$binary"; do
        if [ -x "$path" ]; then
            return 0
        fi
    done
    echo "::error::Router root filesystem is missing executable /usr/bin/$binary"
    return 1
}

verify_built_variant_packages() {
    local variant="$1" manifest package
    manifest="$(find_target_manifest "$variant")" || return 1

    if [ "$variant" = "router" ]; then
        for package in xray-core sing-box; do
            if ! manifest_has_package "$manifest" "$package"; then
                echo "::error::Router package manifest is missing $package"
                return 1
            fi
        done
        verify_staged_binary xray || return 1
        verify_staged_binary sing-box || return 1
    elif [ "$variant" = "ap" ]; then
        for package in xray-core sing-box; do
            if manifest_has_package "$manifest" "$package"; then
                echo "::error::AP package manifest unexpectedly contains $package"
                return 1
            fi
        done
    fi
}

collect_artifacts() {
    local variant="$1" artifact_dir="$2" output_dir image manifest
    local factory_found=false sysupgrade_found=false initramfs_found=false
    output_dir="bin/targets/${TARGET}/${SUBTARGET}"
    mkdir -p "$artifact_dir"

    manifest="$(find_target_manifest "$variant")" || return 1
    cp -v "$manifest" "$artifact_dir/"

    for image in "$output_dir"/*factory*.ubi; do
        [ -f "$image" ] || continue
        cp -v "$image" "$artifact_dir/"
        factory_found=true
    done
    for image in "$output_dir"/*sysupgrade*.bin; do
        [ -f "$image" ] || continue
        cp -v "$image" "$artifact_dir/"
        sysupgrade_found=true
    done
    for image in "$output_dir"/*initramfs*.itb; do
        [ -f "$image" ] || continue
        cp -v "$image" "$artifact_dir/"
        initramfs_found=true
    done

    if [ "$factory_found" != true ] || [ "$sysupgrade_found" != true ] || [ "$initramfs_found" != true ]; then
        echo "::error::Missing firmware image for $variant (factory=$factory_found, sysupgrade=$sysupgrade_found, initramfs=$initramfs_found)"
        return 1
    fi
}

reset_variant_outputs() {
    local artifact_dir="$1" output_dir
    output_dir="bin/targets/${TARGET}/${SUBTARGET}"
    mkdir -p "$artifact_dir" "$output_dir"
    rm -f "$artifact_dir"/*
    rm -f "$output_dir"/*factory*.ubi "$output_dir"/*sysupgrade*.bin \
        "$output_dir"/*initramfs*.itb "$output_dir"/openwrt-"$TARGET"-"$SUBTARGET"-*.manifest
}

build_variants() {
    BUILD_TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/openwrt-build.XXXXXX")"
    trap 'rm -rf "$BUILD_TMP_DIR"' EXIT
    VARIANT_COUNT=$(echo "$VARIANTS" | wc -w)
    VARIANT_IDX=0
    BUILD_START=$(date +%s)

    for VARIANT in $VARIANTS; do
        VARIANT_IDX=$((VARIANT_IDX + 1))
        VARIANT_START=$(date +%s)
        echo ""
        echo "============================================================"
        echo "=== [$VARIANT_IDX/$VARIANT_COUNT] Building variant: $VARIANT ==="
        echo "=== Started: $(date -u +'%Y-%m-%dT%H:%M:%SZ') ==="
        echo "============================================================"

        VARIANT_DIR="$PROJECT_ROOT/variants/$VARIANT"
        ARTIFACT_DIR="$PROJECT_ROOT/artifacts/$VARIANT"
        reset_variant_outputs "$ARTIFACT_DIR"

        # 1. Copy overlay files (clear previous variant's files first)
        rm -rf files/etc 2>/dev/null || true
        if [ -d "$VARIANT_DIR/etc" ]; then
            cp -r "$VARIANT_DIR/etc" files/
            echo "--- Copied overlay files ---"
            find files/etc -type f | sort
        fi

        # 2. Generate configuration
        if [ ! -f "$VARIANT_DIR/build.config" ]; then
            echo "::error file=$VARIANT_DIR/build.config::Config file not found"
            exit 1
        fi
        cp "$VARIANT_DIR/build.config" .config

        # Strict config validation via kconfig's native strict mode.
        # - KCONFIG_WARN_UNKNOWN_SYMBOLS=1: warn on any CONFIG_X in .config that
        #   kconfig doesn't recognize (typos, removed packages, wrong target, etc.)
        # - KCONFIG_WERROR=1: treat those warnings as errors (non-zero exit)
        # This replaces the previous BEFORE/AFTER diff linter which only covered
        # CONFIG_PACKAGE_*=y and missed CONFIG_TARGET_*, CONFIG_KERNEL_*, =m,
        # value changes, and multi-target conflicts. Kconfig's own symbol table
        # is the authoritative source of truth.
        # Note: must run AFTER prepare_openwrt + merge_pr_21495 +
        # update_feeds, otherwise patch-introduced symbols would false-positive.
        #
        # IMPORTANT: pass these env vars ONLY to the defconfig invocation,
        # do NOT export them globally. Otherwise they leak into target/compile
        # (kernel build's syncconfig), which then fails because OpenWrt's
        # defconfig-generated .config contains 'not set' lines for symbols
        # from other architectures (ARM/X86/PPC) that the aarch64 kernel
        # symbol table doesn't recognize - 945 false positives, all fatal
        # under KCONFIG_WERROR.
        DEFCONFIG_LOG="$BUILD_TMP_DIR/defconfig-$VARIANT.log"
        DEFCONFIG_FAILED=false
        if ! env KCONFIG_WARN_UNKNOWN_SYMBOLS=1 KCONFIG_WERROR=1 \
                make defconfig 2>&1 | tee "$DEFCONFIG_LOG"; then
            DEFCONFIG_FAILED=true
        fi
        # Some Kconfig versions print recursive dependency errors but still
        # return success after writing a partial .config. Treat their error
        # diagnostics as fatal regardless of the process exit code.
        if grep -Eq '(^|:)error:|recursive dependency detected' "$DEFCONFIG_LOG"; then
            DEFCONFIG_FAILED=true
        fi
        if [ "$DEFCONFIG_FAILED" = true ]; then
            echo ""
            echo "::error file=$VARIANT_DIR/build.config::Config validation failed (see kconfig warnings above)"
            echo "Common causes:"
            echo "  - Typo in CONFIG_X name (check spelling against OpenWrt Config.in)"
            echo "  - Package removed/renamed in current OpenWrt/feeds version"
            echo "  - Wrong target/device for this branch"
            echo "  - Invalid value (must be y/m/n/\"string\"/number; first char matters)"
            echo ""
            echo "Annotated errors (also visible on PR Files changed page):"
            # Convert kconfig warnings/errors to GitHub Actions ::error annotations
            # so they show up inline on the PR diff view.
            # Format 1: .config:NN:warning: <message>
            # Format 2: .config:NN: *** <message>  (kconfig parser hard error)
            # The line number in .config matches build.config (we cp'd it).
            CI_FILE="$VARIANT_DIR/build.config"
            while IFS= read -r line; do
                # Match kconfig warning format: .config:NN:warning: <msg>
                if [[ "$line" =~ ^\.config:([0-9]+):warning:\ (.+)$ ]]; then
                    echo "::error file=$CI_FILE,line=${BASH_REMATCH[1]}::${BASH_REMATCH[2]}"
                # Match kconfig parser error format: .config:NN: *** <msg>
                elif [[ "$line" =~ ^\.config:([0-9]+):\ \*\*\*\ (.+)$ ]]; then
                    echo "::error file=$CI_FILE,line=${BASH_REMATCH[1]}::${BASH_REMATCH[2]}"
                fi
            done < "$DEFCONFIG_LOG"
            exit 1
        fi

        # Run defconfig a second time to ensure dependency convergence.
        # If the second run changes .config, that indicates unstable config
        # (dependency cycle or incomplete resolution) - treat as error.
        FIRST_PASS_CONFIG="$BUILD_TMP_DIR/config-first-pass-$VARIANT"
        cp .config "$FIRST_PASS_CONFIG"
        if ! env KCONFIG_WARN_UNKNOWN_SYMBOLS=1 KCONFIG_WERROR=1 \
                make defconfig 2>&1 | tee "$DEFCONFIG_LOG" ||
                grep -Eq '(^|:)error:|recursive dependency detected' "$DEFCONFIG_LOG"; then
            echo "::error file=$VARIANT_DIR/build.config::Second defconfig validation failed"
            exit 1
        fi
        if ! diff -q "$FIRST_PASS_CONFIG" .config >/dev/null; then
            echo "::error file=$VARIANT_DIR/build.config::defconfig did not converge (2nd run changed .config)"
            echo "This indicates unstable config - check for dependency conflicts."
            diff "$FIRST_PASS_CONFIG" .config | head -30
            exit 1
        fi
        verify_resolved_variant_config "$VARIANT"

        # 3. Download sources
        DL_START=$(date +%s)
        for i in 1 2 3; do
            echo "Download attempt $i/3..."
            if make download -j"$JOBS" V=s; then break; fi
            if [ $i -eq 3 ]; then
                echo "::error::Download failed after 3 attempts"
                exit 1
            fi
            sleep 30
        done
        DL_SEC=$(( $(date +%s) - DL_START ))
        echo "--- Download completed in ${DL_SEC}s ---"

        BUILD_V_START=$(date +%s)
        make -j"$JOBS" V=w || make -j1 V=w || make -j1 V=s
        BUILD_V_SEC=$(( $(date +%s) - BUILD_V_START ))
        echo "--- Build completed in ${BUILD_V_SEC}s ---"

        # 4. Verify requested packages are embedded in this variant's image
        verify_built_variant_packages "$VARIANT"

        # 5. Collect artifacts
        collect_artifacts "$VARIANT" "$ARTIFACT_DIR"
        echo "--- Artifacts for $VARIANT ---"
        ls -lh "$ARTIFACT_DIR/"

        VARIANT_SEC=$(( $(date +%s) - VARIANT_START ))
        echo ""
        echo "=== [$VARIANT_IDX/$VARIANT_COUNT] $VARIANT done in ${VARIANT_SEC}s ==="
    done

    TOTAL_SEC=$(( $(date +%s) - BUILD_START ))
    echo ""
    echo "=== All variants completed in ${TOTAL_SEC}s ==="
    rm -rf "$BUILD_TMP_DIR"
    trap - EXIT
}

# ── Entry point ──────────────────────────────────────────────────────────
main() {
    show_info
    check_disk_space

    # Ask if we should install deps (skip if running in a CI environment)
    if [ -z "${CI:-}" ] && [ -z "${GITHUB_ACTIONS:-}" ]; then
        if ! command -v make &>/dev/null || ! command -v gcc &>/dev/null; then
            echo "Build dependencies not found. Install them now? [Y/n]"
            read -r answer
            case "$answer" in
                n*|N*) echo "Please install dependencies manually and re-run." && exit 1 ;;
                *)     install_deps ;;
            esac
        fi
    fi

    prepare_openwrt
    merge_pr_21495
    apply_openwrt_patches
    apply_kernel_patches
    download_bdf_files
    setup_ccache
    update_feeds
    build_variants

    echo ""
    echo "=== ccache stats ==="
    if [ "$USE_CCACHE" = "on" ]; then
        # Use OpenWrt's ccache binary with the correct CCACHE_DIR.
        # System ccache (used by build.sh setup) has a different cache_dir
        # and would show 0/0 stats. OpenWrt sets CCACHE_DIR=$(TOPDIR)/.ccache
        # during build, so we need to replicate that here.
        OPENWRT_CCACHE="$OPENWRT_DIR/staging_dir/host/bin/ccache"
        if [ -x "$OPENWRT_CCACHE" ]; then
            CCACHE_DIR="$OPENWRT_DIR/.ccache" "$OPENWRT_CCACHE" -s
        else
            echo "(OpenWrt ccache binary not found at $OPENWRT_CCACHE)"
            echo "This usually means tools/ccache/compile was skipped."
            ccache -s
        fi
    fi

    echo ""
    echo "=== Build complete ==="
    echo "Artifacts: $PROJECT_ROOT/artifacts/"
    find "$PROJECT_ROOT/artifacts" -type f 2>/dev/null | sort
}

main "$@"
