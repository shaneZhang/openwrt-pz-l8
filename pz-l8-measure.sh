#!/bin/sh
set -eu
seconds=${1:-20}
case "$seconds" in ''|*[!0-9]*) exit 2 ;; esac
[ "$seconds" -ge 1 ] && [ "$seconds" -le 300 ] || exit 2
command -v iw >/dev/null || { echo 'iw required' >&2; exit 1; }
radios=$(iw dev | awk '$1 == "Interface" {print $2}')
[ -n "$radios" ] || { echo 'No active wireless interface' >&2; exit 1; }
work=$(mktemp -d /tmp/pzl8.XXXXXX)
trap 'rm -f "$work/before" "$work/after"; rmdir "$work"' EXIT

sample() {
	awk '/^cpu[0-9]+ / {print $1, $2+$3+$4+$5+$6+$7+$8+$9, $5+$6, $8}' /proc/stat
	for dev in $radios; do
		iw dev "$dev" station dump | awk -v dev="$dev" '
			/^Station / { id=dev "/" $2 }
			$1=="signal:" || ($2=="bitrate:" && ($1=="rx" || $1=="tx")) || ($1=="connected" && $2=="time:") {print id, "info", $0}
			$1=="tx" && $2=="packets:" {print id, "tx", $3}
			$1=="tx" && $2=="retries:" {print id, "retry", $3}
			$1=="tx" && $2=="failed:" {print id, "fail", $3}
			$1=="tx" && $2=="bytes:" {print id, "down", $3}
			$1=="rx" && $2=="bytes:" {print id, "up", $3}'
	done
}
for dev in $radios; do
	echo "$dev"
	iw dev "$dev" info | awk '$1=="channel" || $1=="type" || $1=="txpower"'
done
for dev in lan1 lan2 lan3 wan eth0 eth1; do
	if speed=$(cat "/sys/class/net/$dev/speed" 2>/dev/null); then
		echo "$dev $speed Mbps"
	fi
done
echo "Software flow offload: $(uci -q get firewall.@defaults[0].flow_offloading || echo unset)"
echo "Sampling for $seconds seconds. Keep the speed test running."
start=$(cut -d' ' -f1 /proc/uptime)
sample > "$work/before"
sleep "$seconds"
sample > "$work/after"
end=$(cut -d' ' -f1 /proc/uptime)
awk -v start="$start" -v end="$end" '
	FNR==NR {if ($1 ~ /^cpu[0-9]+$/) {total[$1]=$2; idle[$1]=$3; soft[$1]=$4}
		else prev[$1,$2]=$3; next}
	$1 ~ /^cpu[0-9]+$/ {dt=$2-total[$1]; if(dt>0)
		printf "%s busy %.1f%% softirq %.1f%%\n",$1,100*(1-($3-idle[$1])/dt),100*($4-soft[$1])/dt; next}
	!($1 in label) {label[$1]=++n}
	$2=="info" {id=$1; split(id,parts,"/"); $1=$2=""; print "client" label[id],parts[1],$0; next}
	{printf "client%d %s ",label[$1],$2
	if (!(($1,$2) in prev) || $3<prev[$1,$2] || end<=start) {print "counter reset"; next}
	d=$3-prev[$1,$2]
	if ($2=="up" || $2=="down") printf "%.1f Mbps\n",8*d/1000000/(end-start)
	else print d}
	END {if (!n) print "No client counters at end of sample"}' "$work/before" "$work/after"
awk '/^(MemAvailable|SwapFree):/' /proc/meminfo
logread | awk '
	/ath11k.*(crash|failed|timeout|reset|restart)/ {fw++}
	/(AP-STA-DISCONNECTED|disassociated|deauthenticated)/ {drop++}
	/(DFS-RADAR-DETECTED|ACS-FAILED)/ {acs++}
	/(Out of memory|oom-kill)/ {oom++}
	END {printf "Retained log lines: ath11k=%d disconnect=%d radar_or_acs=%d oom=%d\n",fw,drop,acs,oom}'
