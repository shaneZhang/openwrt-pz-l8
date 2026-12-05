#!/bin/sh
set -eu

assert_line() {
	file="$1"
	line="$2"
	grep -Fqx "$line" "$file" ||
		{
			echo "builtin package test failed: missing '$line' in $file" >&2
			exit 1
		}
}

for variant in router ap; do
	config="variants/$variant/build.config"
	assert_line "$config" 'CONFIG_LUCI_LANG_zh_Hans=y'
	assert_line "$config" 'CONFIG_PACKAGE_tailscale=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-app-tailscale-community=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-mod-dashboard=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-base-zh-cn=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-dashboard-zh-cn=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-package-manager-zh-cn=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-tailscale-community-zh-cn=y'
	if grep -Eq '^CONFIG_PACKAGE_luci-(app|i18n)-tailscale(=|-zh-cn=)' "$config"; then
		echo "builtin package test failed: obsolete Tailscale LuCI package name in $config" >&2
		exit 1
	fi
done

assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-i18n-firewall-zh-cn=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-i18n-passwall-zh-cn=y'
assert_line variants/ap/build.config 'CONFIG_PACKAGE_luci-i18n-usteer-zh-cn=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_dnsmasq-full=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-app-passwall=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-app-passwall_Nftables_Transparent_Proxy=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Xray=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-app-passwall_INCLUDE_SingBox=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_xray-core=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_sing-box=y'

for package in luci-app-passwall xray-core sing-box; do
	if grep -Fqx "CONFIG_PACKAGE_${package}=y" variants/ap/build.config; then
		echo "builtin package test failed: AP variant enables $package" >&2
		exit 1
	fi
done

grep -Fq 'Openwrt-Passwall/openwrt-passwall.git' build.sh ||
	{
		echo 'builtin package test failed: PassWall feed is not configured' >&2
		exit 1
	}
grep -Fq 'PASSWALL_FEED_SHA=' build.sh ||
	{
		echo 'builtin package test failed: PassWall feed is not pinned' >&2
		exit 1
	}
grep -Fq 'PASSWALL_PACKAGES_FEED_SHA=' build.sh ||
	{
		echo 'builtin package test failed: PassWall packages feed is not pinned' >&2
		exit 1
	}
grep -Fq 'openwrt.org/feed/packages.git^$PACKAGES_FEED_SHA' build.sh ||
	{
		echo 'builtin package test failed: package feed is not pinned before indexing' >&2
		exit 1
	}
if grep -Fq 'pin_feed ' build.sh; then
	echo 'builtin package test failed: feeds are indexed before being pinned' >&2
	exit 1
fi
grep -Fq 'install_configured_feed_packages' build.sh ||
	{
		echo 'builtin package test failed: configured feed package installer is missing' >&2
		exit 1
	}
grep -Fq './scripts/feeds install -p passwall_packages' build.sh ||
	{
		echo 'builtin package test failed: proxy cores are not pinned to the PassWall packages feed' >&2
		exit 1
	}
grep -Fq 'patches/passwall_packages' build.sh ||
	{
		echo 'builtin package test failed: PassWall package patches are not applied' >&2
		exit 1
	}
if [ ! -f patches/passwall_packages/001-dns2socks-source-url.patch ]; then
	echo 'builtin package test failed: dns2socks source URL patch is missing' >&2
	exit 1
fi
grep -Fq 'PKG_SOURCE_URL:=https://downloads.sourceforge.net/project/dns2socks' patches/passwall_packages/001-dns2socks-source-url.patch ||
	{
		echo 'builtin package test failed: dns2socks patch does not restore the SourceForge source' >&2
		exit 1
	}
if grep -Fq './scripts/feeds install -a' build.sh; then
	echo 'builtin package test failed: all feed packages are still installed' >&2
	exit 1
fi
if grep -Eq '^(TELEPHONY|VIDEO)_FEED_SHA=' build.sh; then
	echo 'builtin package test failed: unused telephony/video feed is still enabled' >&2
	exit 1
fi

ATH11K_PATCH=patches/openwrt/003-pz-l8-ath11k-smallbuffers.patch
grep -Fq 'C_DEFINES+= -DCONFIG_ATH11K_SMALLBUFFERS' "$ATH11K_PATCH" ||
	{
		echo 'builtin package test failed: PZ-L8 smallbuffers define is missing' >&2
		exit 1
	}
grep -Fq 'CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_cmcc_pz-l8' "$ATH11K_PATCH" ||
	{
		echo 'builtin package test failed: smallbuffers build is not scoped to PZ-L8' >&2
		exit 1
	}
if grep -q 'kmod-ath11k-smallbuffers' variants/*/build.config; then
	echo 'builtin package test failed: obsolete ath11k package variant is selected' >&2
	exit 1
fi

echo 'builtin package configuration checks passed'
