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
touch "$OUTPUT/device-factory.ubi" "$OUTPUT/device-sysupgrade.bin" "$OUTPUT/device-initramfs.itb"
collect_artifacts router "$TEST_ROOT/artifacts/router"
test "$(find "$TEST_ROOT/artifacts/router" -type f | wc -l | tr -d ' ')" = 3

reset_variant_outputs "$TEST_ROOT/artifacts/ap"
touch "$OUTPUT/device-factory.ubi" "$OUTPUT/device-sysupgrade.bin"
if collect_artifacts ap "$TEST_ROOT/artifacts/ap"; then
    echo "artifact collection reused stale output from the previous variant" >&2
    exit 1
fi

echo "PASS: artifact collection rejects incomplete firmware output"
