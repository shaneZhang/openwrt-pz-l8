#!/bin/sh
set -eu

file=/lib/netifd/wireless/mac80211.sh
grep -qx 'cmcc,pz-l8' /tmp/sysinfo/board_name || {
	echo 'Unsupported board' >&2
	exit 1
}
hash() {
	sum=$(sha256sum "$1") || exit 1
	printf '%s\n' "${sum%% *}"
}
old1=e7422bb77474244f18225d871e3266a17e26cb6a092d3fc16c4afab31cc717fe
old2=21de9e211abeeeb93463207f052ddc47993e09f97aa602f9395f0fe28ce6f6fe
new1=dac611edded73daaa465b225554488283f9eebb173d80e8657d6e3d3b6b61af5
new2=0599d734129ac5b98dda9180961ad2638fac1dd3a97341ae71b6301437969f9a
case "${1:-check}" in
	center-apply|center-check|center-rollback)
		file=/usr/share/ucode/wifi/hostapd.uc
		old1=ab6e667b4ec93c5878b3ddd651cac980949d9a1a13085a2c75d0252fb5859db6
		new1=e848c31f7cc46912b22b808e8f5898b90d5ebc6fcb3cce2fb267c4f4fc163763
		old2=$old1
		new2=$new1
		set -- "${1#center-}"
		;;
esac
backup=$file.pre-acs
current=$(hash "$file")
case "${1:-check}:$current" in
	check:$old1|check:$old2) echo 'Compatible. Run with apply to install.'; exit 0 ;;
	check:$new1|check:$new2) echo 'Already patched'; exit 0 ;;
	apply:$old1) expected=$new1 ;;
	apply:$old2) expected=$new2 ;;
	rollback:$new1) expected=$old1 ;;
	rollback:$new2) expected=$old2 ;;
	*) echo 'Unsupported version or action. Use check, apply or rollback.' >&2; exit 1 ;;
esac

tmp=$(mktemp "$file.XXXXXX")
trap 'rm -f "$tmp"' EXIT
if [ "$1" = apply ]; then
	if [ "${file##*/}" = hostapd.uc ]; then
		sed 's/= config.channel + delta\[\(.*\)\];/= config.channel ? config.channel + delta[\1] : 0;/' "$file" > "$tmp"
	else
	awk '/if \(!config.channel \|\| config.channel == / {
		print "\t\tif (config.channel == \047auto\047 || config.channel == \0470\047)"
		print "\t\t\tconfig.acs_exclude_dfs ??= true;"
		print "\t\telse if (!config.channel)"
		next
	} { print }' "$file" > "$tmp"
	fi
	if [ ! -e "$backup" ]; then
		cp -p "$file" "$backup"
	fi
	[ "$(hash "$backup")" = "$current" ] || { echo 'Backup mismatch' >&2; exit 1; }
else
	cp "$backup" "$tmp"
fi
[ "$(hash "$tmp")" = "$expected" ] || { echo 'Checksum mismatch' >&2; exit 1; }
case "$file" in
	*.uc) chmod 644 "$tmp" ;;
	*) chmod 755 "$tmp" ;;
esac
mv "$tmp" "$file"
echo 'Wireless backend updated. Run wifi reload over Ethernet to activate.'
