#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
archive=${1:?Specify the original REV02 zip}
out=${2:?Specify a new QSDK working directory}
command -v unsquashfs >/dev/null || { echo 'Install squashfs-tools first' >&2; exit 1; }
mkdir "$out"
out=$(cd "$out" && pwd)
work=$(mktemp -d)
trap 'rm -f "$work"/{stock.bin,root.sq,kernel.fit,wifi_fw.sq,bt_fw.sq}; rmdir "$work"' EXIT
unzip -p "$archive" wKj0iGSZRi6AbtrSAY0fmKqN-Tw558.bin > "$work/stock.bin"
if command -v sha256sum >/dev/null; then
    sum=$(sha256sum "$work/stock.bin")
else
    sum=$(shasum -a 256 "$work/stock.bin")
fi
[[ ${sum%% *} = d45372cad17129938c85aa75327539933eed979d8069c083189f60565dbabee4 ]] ||
    { echo 'Unexpected REV02 image' >&2; exit 1; }

# Only this verified FIT layout is supported. Skip the UBI EC and VID pages.
perl -0777 -e '
    my $image = <STDIN>;
    open my $kernel, ">", "$ARGV[0]/kernel.fit" or die $!;
    open my $root, ">", "$ARGV[0]/root.sq" or die $!;
    open my $wifi, ">", "$ARGV[0]/wifi_fw.sq" or die $!;
    open my $bt, ">", "$ARGV[0]/bt_fw.sq" or die $!;
    my @volumes=($kernel,$wifi,$bt,$root);
    for (my $off=1644508; $off+131072<=length($image); $off+=131072) {
        my ($id,$lnum)=unpack("NN",substr($image,$off+2056,8));
        next if $id>3;
        my $fh = $volumes[$id];
        seek $fh, $lnum*126976, 0 or die $!;
        print $fh substr($image,$off+4096,126976) or die $!;
    }
' "$work" < "$work/stock.bin"
checkout() {
    local dest=$1 project=$2 revision=$3
    git init -q "$dest"
    git -C "$dest" remote add origin "https://git.codelinaro.org/clo/qsdk/oss/$project.git"
    git -C "$dest" fetch -q --depth=1 origin "$revision"
    git -C "$dest" checkout -q --detach "$revision"
}
checkout "$out" system/openwrt_repo 431c69b42e382f1103df096a39c6e894ab43524f
checkout "$out/qca/feeds/nss-host" system/feeds/nss-host b29c9ccef5df9e4742cf2eb06fd37664addbbb90
checkout "$out/qca/feeds/ssdk" system/feeds/ssdk 1b9db2d9ec1d1d186ae6395e715b498be64fdf56
checkout "$out/qca/src/qca-nss-drv" lklm/nss-drv 7dcdf1fecd8250d2efe3e4c814336df08cbb9fbd
checkout "$out/qca/src/qca-nss-dp" lklm/nss-dp e0c89348d5ad99559ce2fbe15d37b3b5bc66aa03
checkout "$out/qca/src/qca-nss-ecm" lklm/qca-nss-ecm c115aec34867b582e2e5ea79fc5315971e0e953c
checkout "$out/qca/src/qca-nss-clients" lklm/nss-clients b93c72c1b72c591c2ddc2f0b24f0e2b457720118
checkout "$out/qca/src/qca-ssdk" lklm/qca-ssdk c9bc3bc34eaaac78083573524097356e2dcc1b66
git -C "$out" apply "$here/rev02.patch"
cp "$here/rev02.config" "$out/.config"
cp "$here/ubinize-ipq50xx.cfg" "$out/target/linux/ipq/image/"
mkdir -p "$out/rev02" "$out/files/lib/firmware"
unsquashfs -cat "$work/wifi_fw.sq" bdwlan.bin qcn6122/bdwlan.bin >/dev/null
unsquashfs -cat "$work/bt_fw.sq" image/bt_fw_patch.mdt >/dev/null
for volume in wifi_fw bt_fw; do
    mv "$work/$volume.sq" "$out/rev02/"
done
perl -0777 -e '
    my $fit=<STDIN>;
    for my $off (2677368,2737240) {
        my ($magic,$size)=unpack("NN",substr($fit,$off,8));
        die "invalid FDT" unless $magic==0xd00dfeed && $off+$size<=length($fit);
        my $dtb=substr($fit,$off,$size);
        $dtb =~ /qcom,ipq5018-(mp02\.[12])\x00/ or die "unknown board";
        my $name=$1;
        die "no NSS" unless $dtb =~ /nss-common\x00/ && $dtb =~ /nss\@40000000\x00/;
        open my $fh, ">", "$ARGV[0]/qcom-ipq5018-$name.dtb" or die $!;
        print $fh $dtb or die $!;
    }
' "$out/rev02" < "$work/kernel.fit"
for id in mp02.1 mp02.2; do test -s "$out/rev02/qcom-ipq5018-$id.dtb"; done
fw=lib/firmware/qca-nss0-retail.bin
unsquashfs -cat "$work/root.sq" "$fw" > "$out/files/$fw"
test "$(wc -c < "$out/files/$fw")" -eq 761676
echo "REV02 board files prepared in $out. Requires the complete matching QSDK kernel and vendor feeds before building."
