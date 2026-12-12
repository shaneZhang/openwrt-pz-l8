#!/usr/bin/env bash
set -eo pipefail
export LC_ALL=C
cd "${1:-qsdk-rev02}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
lib=target/linux/ipq/base-files/lib
sed -e 's|/proc/device-tree/model|$work/model|g' -e 's|/tmp/sysinfo|$work/sysinfo|g' "$lib/ipq806x.sh" > "$work/board.sh"
sed -e '/^\. \/lib\/ipq806x.sh/d' -e 's|"/tmp"|"$work"|' -e 's|/lib/firmware|"$work"/firmware|g' "$lib/read_caldata_to_fs.sh" > "$work/cal.sh"
source "$work/board.sh"
source "$work/cal.sh"
find_mtd_part() { printf '%s\n' "$work/art"; }
perl -e 'for (0..299) {print chr($_%256) x 1024}' > "$work/art"
for index in 1 2; do
    dtb="rev02/qcom-ipq5018-mp02.$index.dtb"
    strings "$dtb" | grep -F 'Qualcomm Technologies, Inc. IPQ5018/AP-MP02.' > "$work/model"
    IPQ806X_BOARD_NAME=
    IPQ806X_MODEL=
    ipq806x_board_detect
    test "$(ipq806x_board_name)" = "ap-mp02.$index"
    do_load_ipq4019_board_bin
    dd if="$work/art" bs=1024 skip=4 count=128 2>/dev/null | cmp - "$work/firmware/IPQ5018/caldata.bin"
    dd if="$work/art" bs=1024 skip=154 count=128 2>/dev/null | cmp - "$work/firmware/qcn6122/caldata_$index.bin"
done
bash scripts/mkits.sh -D qcom-ipq50xx-mpxx -o "$work/test.its" -k "$work/kernel" \
    -d rev02/qcom-ipq5018-mp02.2.dtb -d rev02/qcom-ipq5018-mp02.1.dtb \
    -C lzma -a 0x41208000 -e 0x41208000 -A arm -v 4.4.60
for index in 1 2; do
    grep -Fq "config@mp02.$index {" "$work/test.its"
    grep -Fq "fdt@mp02.$index {" "$work/test.its"
done
echo 'PASS: both OEM DTBs, FIT configuration names and ART slices'
