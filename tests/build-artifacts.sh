#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/pz-l8-artifacts.XXXXXX")"
trap 'rm -rf "$TEST_ROOT"' EXIT

mkdir -p "$TEST_ROOT/variants/router" "$TEST_ROOT/bin/targets/qualcommax/ipq50xx"
touch "$TEST_ROOT/variants/router/build.config"

sed -e '/^main "\$@"$/d' \
    -e "s|^SCRIPT_DIR=.*|SCRIPT_DIR=\"$TEST_ROOT\"|" \
    "$ROOT/build.sh" > "$TEST_ROOT/build-under-test.sh"
cd "$TEST_ROOT"
source "$TEST_ROOT/build-under-test.sh"

OUTPUT="$TEST_ROOT/bin/targets/qualcommax/ipq50xx"
MANIFEST="$OUTPUT/openwrt-qualcommax-ipq50xx-cmcc_pz-l8.manifest"
ROOTFS="$TEST_ROOT/build_dir/target-aarch64_cortex-a53_musl/root-qualcommax"
FAILURE_LOG="$TEST_ROOT/expected-failure.log"
mkdir -p "$ROOTFS/usr/bin"
printf '%s\n' 'xray-core - 1.0' 'sing-box - 1.0' > "$MANIFEST"
touch "$ROOTFS/usr/bin/xray" "$ROOTFS/usr/bin/sing-box"
chmod +x "$ROOTFS/usr/bin/xray" "$ROOTFS/usr/bin/sing-box"

verify_built_variant_packages router

touch "$OUTPUT/device-factory.ubi" "$OUTPUT/device-sysupgrade.bin" "$OUTPUT/device-initramfs.itb"
collect_artifacts router "$TEST_ROOT/artifacts/router"
test "$(find "$TEST_ROOT/artifacts/router" -type f | wc -l | tr -d ' ')" = 4

rm -f "$ROOTFS/usr/bin/xray"
if verify_built_variant_packages router >"$FAILURE_LOG" 2>&1; then
    echo "package verification accepted a router rootfs without xray" >&2
    exit 1
fi
touch "$ROOTFS/usr/bin/xray"
chmod +x "$ROOTFS/usr/bin/xray"
printf '%s\n' 'xray-core - 1.0' > "$MANIFEST"
if verify_built_variant_packages router >"$FAILURE_LOG" 2>&1; then
    echo "package verification accepted a router manifest without sing-box" >&2
    exit 1
fi

reset_variant_outputs "$TEST_ROOT/artifacts/ap"
test ! -e "$MANIFEST"
touch "$OUTPUT/device-factory.ubi" "$OUTPUT/device-sysupgrade.bin" "$OUTPUT/device-initramfs.itb"
if collect_artifacts ap "$TEST_ROOT/artifacts/ap" >"$FAILURE_LOG" 2>&1; then
    echo "artifact collection accepted output without a device manifest" >&2
    exit 1
fi

printf '%s\n' 'base-files - 1.0' > "$MANIFEST"
verify_built_variant_packages ap
rm -f "$OUTPUT/device-initramfs.itb"
if collect_artifacts ap "$TEST_ROOT/artifacts/ap" >"$FAILURE_LOG" 2>&1; then
    echo "artifact collection reused stale output from the previous variant" >&2
    exit 1
fi

echo "PASS: artifact and proxy package verification rejects incomplete output"
