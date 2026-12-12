#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/build.yml"
BUILD_SCRIPT="$ROOT/build.sh"
SIGNATURE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/pz-l8-signature.XXXXXX")"
trap 'rm -rf "$SIGNATURE_ROOT"' EXIT

if grep 'uses:' "$WORKFLOW" | grep -Ev 'uses: [^ ]+@[0-9a-f]{40}( +# .+)?$' >/dev/null; then
    echo "workflow contains an action reference that is not pinned to a commit" >&2
    exit 1
fi

grep -q '^permissions:$' "$WORKFLOW"
grep -q "needs.build.result == 'success'" "$WORKFLOW"
grep -Fq "github.event_name == 'push'" "$WORKFLOW"
grep -Fq "github.ref == format('refs/heads/{0}', github.event.repository.default_branch)" "$WORKFLOW"
grep -Fq 'id: release_meta' "$WORKFLOW"
grep -Fq 'tag_name: ${{ steps.release_meta.outputs.tag }}' "$WORKFLOW"
grep -Fq 'openwrt-pz-l8-packages-$VARIANT.manifest' "$WORKFLOW"
grep -q "'.github/workflows/build.yml'" "$WORKFLOW"
grep -q 'git ls-files -s -z' "$WORKFLOW"
test "$(grep -c 'persist-credentials: false' "$WORKFLOW")" = 3
grep -q 'head_repository.full_name' "$WORKFLOW"
grep -q 'type == \"array\"' "$WORKFLOW"
grep -q '.path == \".github/workflows/build.yml\"' "$WORKFLOW"
grep -q '.event == \"push\" or .event == \"workflow_dispatch\"' "$WORKFLOW"
grep -q 'name: Cache source-built toolchain' "$WORKFLOW"
grep -Fq 'key: toolchain-' "$WORKFLOW"
grep -Fq 'steps.owsha.outputs.toolchain-config-key' "$WORKFLOW"

if awk '
    /name: Cache host tools/ { in_cache=1 }
    in_cache && /restore-keys:/ { found=1 }
    in_cache && /name: Build variants/ { exit found ? 0 : 1 }
    END { if (in_cache && !found) exit 1 }
' "$WORKFLOW"; then
    echo "host-tools cache permits cross-commit fallback restoration" >&2
    exit 1
fi

if grep -q 'downloads.openwrt.org/snapshots/targets' "$BUILD_SCRIPT"; then
    echo "build still depends on a rolling snapshot toolchain" >&2
    exit 1
fi

grep -q -- '--fail --location --retry 5' "$BUILD_SCRIPT"
grep -q 'Missing firmware image' "$BUILD_SCRIPT"
grep -q 'PACKAGES_FEED_SHA=' "$BUILD_SCRIPT"
grep -q 'verify_sha256' "$BUILD_SCRIPT"
grep -Fq 'recursive dependency detected' "$BUILD_SCRIPT"
grep -q '^PR_21495_BASE_SHA=' "$BUILD_SCRIPT"
grep -Fq 'patches/upstream/21495.patch' "$BUILD_SCRIPT"
if grep -E 'git fetch .*PR_21495' "$BUILD_SCRIPT"; then
    echo "CI requires remote PR objects" >&2
    exit 1
fi
git apply --stat "$ROOT/patches/upstream/21495.patch" >/dev/null
if grep -Fq 'origin/$OPENWRT_BRANCH...$PR_21495_SHA' "$BUILD_SCRIPT"; then
    echo "build derives the pinned PR patch from a moving branch" >&2
    exit 1
fi
if grep -q '/tmp/defconfig\|/tmp/\.config-first-pass' "$BUILD_SCRIPT"; then
    echo "build uses predictable shared temporary files" >&2
    exit 1
fi

git -C "$SIGNATURE_ROOT" init -q
mkdir -p "$SIGNATURE_ROOT/variants/router/etc"
touch "$SIGNATURE_ROOT/variants/router/etc/base"
git -C "$SIGNATURE_ROOT" add variants
if command -v sha256sum >/dev/null 2>&1; then
    BASE_SIGNATURE=$(git -C "$SIGNATURE_ROOT" ls-files -s -z | sha256sum | awk '{print $1}')
else
    BASE_SIGNATURE=$(git -C "$SIGNATURE_ROOT" ls-files -s -z | shasum -a 256 | awk '{print $1}')
fi
touch "$SIGNATURE_ROOT/variants/router/etc/payload name"
git -C "$SIGNATURE_ROOT" add variants
if command -v sha256sum >/dev/null 2>&1; then
    CHANGED_SIGNATURE=$(git -C "$SIGNATURE_ROOT" ls-files -s -z | sha256sum | awk '{print $1}')
else
    CHANGED_SIGNATURE=$(git -C "$SIGNATURE_ROOT" ls-files -s -z | shasum -a 256 | awk '{print $1}')
fi
test "$BASE_SIGNATURE" != "$CHANGED_SIGNATURE"

echo "PASS: GitHub Actions reproducibility invariants hold"
