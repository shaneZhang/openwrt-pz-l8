#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
source_file=package/network/config/wifi-scripts/files-ucode/usr/share/ucode/wifi/hostapd.uc
tmp=$(mktemp -d)
trap 'rm -f "$tmp/hostapd.uc" "$tmp/check.uc"; rmdir "$tmp"' EXIT
git -C "$root/openwrt" show "HEAD:$source_file" > "$tmp/hostapd.uc"
(cd "$tmp" && git apply -p10 "$root/patches/openwrt/007-pz-l8-acs-center.patch")
{
	printf '%s\n' 'for (let c in [0, 36, 40, 44, 48, 52, 56, 60, 64]) {' \
		'let config = {channel: c, channel_offset: 0};'
	sed -n '/let delta = \[ -6, 6, 2, -2 \];/,+1p' "$tmp/hostapd.uc"
	printf '%s\n' 'let expected = c == 0 ? 0 : (c < 52 ? 42 : 58);' \
		'if (config.vht_oper_centr_freq_seg0_idx !== expected) die("bad center for " + c);' '}'
} > "$tmp/check.uc"
"${UCODE:-ucode}" "$tmp/check.uc"
