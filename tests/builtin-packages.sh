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
	assert_line "$config" 'CONFIG_PACKAGE_tailscale=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-app-tailscale=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-mod-dashboard=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-base-zh-cn=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-dashboard-zh-cn=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-package-manager-zh-cn=y'
	assert_line "$config" 'CONFIG_PACKAGE_luci-i18n-tailscale-zh-cn=y'
done

assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-i18n-firewall-zh-cn=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-i18n-passwall-zh-cn=y'
assert_line variants/ap/build.config 'CONFIG_PACKAGE_luci-i18n-usteer-zh-cn=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_dnsmasq-full=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-app-passwall=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-app-passwall_Nftables_Transparent_Proxy=y'
assert_line variants/router/build.config 'CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Xray=y'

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

echo 'builtin package configuration checks passed'
