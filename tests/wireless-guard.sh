#!/bin/sh
set -eu

PATCH_FILE="${1:-patches/openwrt/002-pz-l8-wireless-guard.patch}"

fail() {
	echo "wireless guard test failed: $*" >&2
	exit 1
}

test -f "$PATCH_FILE" || fail "missing patch: $PATCH_FILE"
DEFAULT_FILE="patches/openwrt/006-pz-l8-wireless-defaults.patch"
test -f "$DEFAULT_FILE" || fail "missing patch: $DEFAULT_FILE"

grep -Fq 'cmcc,pz-l8' "$PATCH_FILE" ||
	fail "guard is not scoped to the PZ-L8 board"
grep -Fq "config.band == '5g'" "$PATCH_FILE" ||
	fail "160 MHz fallback is not scoped to 5 GHz"
grep -Fq 'files-ucode/lib/netifd/wireless/mac80211.sh' "$PATCH_FILE" ||
	fail "160 MHz fallback does not patch the ucode backend used by the firmware"
grep -Fq "config.htmode = 'HE80'" "$PATCH_FILE" ||
	fail "HE160 does not fall back to HE80"
grep -Fq "case 'sae-compat':" "$PATCH_FILE" ||
	fail "ucode does not parse sae-compat as transition mode"
grep -Fq 'sae-mixed*|sae-compat*' "$PATCH_FILE" ||
	fail "sae-compat is not parsed as WPA2/WPA3 transition mode"
grep -Fq "config.channel == 'auto'" "$DEFAULT_FILE" ||
	fail "automatic channel selection is not handled"
grep -Fq "config.acs_exclude_dfs ??= true" "$DEFAULT_FILE" ||
	fail "automatic selection should exclude DFS by default"
grep -Fq "else if (!config.channel)" "$DEFAULT_FILE" ||
	fail "only a missing channel should default to 36"
grep -Fq "config.channel = 36" "$DEFAULT_FILE" ||
	fail "missing channel does not default to non-DFS channel 36"
grep -Fq "config.htmode = 'HE80'" "$DEFAULT_FILE" ||
	fail "empty htmode does not default to HE80"

echo "wireless guard patch checks passed"
