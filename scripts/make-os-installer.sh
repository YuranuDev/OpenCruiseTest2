#!/usr/bin/env bash
# OS インストーラーのフォルダを作る。ふつうは scripts/build-os.sh(--build のあと、または --installer)から呼ばれる。
#   scripts/make-os-installer.sh <イメージのフォルダ(tmp/deploy/images/<機種>)> <イメージ名-機種> <出力フォルダ>
#
# できるもの: <出力フォルダ>/opencruise-os-installer-<ビルド番号>/
#   EFI/BOOT/bootx64.efi・grub.cfg   USB メモリから起動するためのもの(GRUB)
#   opencruise-os/bzImage・initrd    インストーラーの小さな起動環境
#   opencruise-os/<イメージ>.wic.zst  OS のイメージ(圧縮)
#   opencruise-os/manifest           ビルド番号・大きさ・sha256
#   install.sh                       ディスクを選んで書き込む(scripts/installer/os-install.sh)
#   README.txt                       使い方
# 使い方: フォルダの「中身」を FAT32 の USB メモリの直下へコピーし、対象の PC をその USB メモリで起動する。
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dep="${1:?イメージのフォルダを指定してください}"
name="${2:?イメージ名-機種 を指定してください(例: opencruise-image-intel-corei7-64)}"
out="${3:?出力フォルダを指定してください}"
die() { echo "エラー: $*" >&2; exit 1; }
newest() { ls -t "$@" 2>/dev/null | head -n 1; }

wic="$(newest "$dep/$name"*.wic)"
initrd="$(newest "$dep"/opencruise-installer-initramfs-*.cpio.gz)"
idf="$(newest "$dep/$name"*.os-build-id)"
kernel="$dep/bzImage"; efi="$dep/grub-efi-bootx64.efi"
[ -f "$wic" ] || die "OS のイメージ($dep/$name*.wic)がありません"
[ -f "$initrd" ] || die "インストーラーの起動環境($dep/opencruise-installer-initramfs-*.cpio.gz)がありません"
[ -f "$kernel" ] || die "カーネル($kernel)がありません"
[ -f "$efi" ] || die "GRUB($efi)がありません"
command -v zstd >/dev/null || die "zstd がありません(sudo apt install zstd)"
build="$(cat "$idf" 2>/dev/null || true)"
[[ "$build" =~ ^[0-9]{14}$ ]] || die "OS のビルド番号($dep/$name*.os-build-id)がありません"

mkdir -p "$out"
dir="$out/opencruise-os-installer-$build"
tmp="$(mktemp -d "$out/.installer.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/EFI/BOOT" "$tmp/opencruise-os"
cp -L "$efi" "$tmp/EFI/BOOT/bootx64.efi"
cp -L "$kernel" "$tmp/opencruise-os/bzImage"
cp -L "$initrd" "$tmp/opencruise-os/initrd"
# Windows の git で取り出したリポジトリ(改行が CRLF)から作っても動くよう、改行を LF にそろえる
tr -d '\r' < "$HERE/installer/os-grub.cfg" | sed "s/@BUILD@/$build/g" > "$tmp/EFI/BOOT/grub.cfg"
tr -d '\r' < "$HERE/installer/os-install.sh" > "$tmp/install.sh"; chmod 755 "$tmp/install.sh"

img="opencruise-os-$build.wic.zst"
echo "OS のイメージを圧縮しています: $(basename "$wic")"
raw_size="$(stat -Lc %s "$wic")"
raw_sha="$(sha256sum < "$wic" | cut -d' ' -f1)"
zstd -T0 -10 -q "$wic" -o "$tmp/opencruise-os/$img" -f
[ "$(stat -c %s "$tmp/opencruise-os/$img")" -lt 4294967295 ] || die "圧縮したイメージが 4GB を超え、FAT32 の USB メモリに入りません"
{
    echo "build=$build"
    echo "image=$img"
    echo "image_sha256=$(sha256sum < "$tmp/opencruise-os/$img" | cut -d' ' -f1)"
    echo "raw_size=$raw_size"
    echo "raw_sha256=$raw_sha"
} > "$tmp/opencruise-os/manifest"
need_gb="$(awk -v b="$raw_size" 'BEGIN { printf "%d", b / 1000000000 + 1 }')"
# Windows のメモ帳でも読めるよう、BOM と CRLF を付ける
{ printf '\xef\xbb\xbf'; tr -d '\r' < "$HERE/installer/os-README.txt" | sed -e "s/@BUILD@/$build/g" -e "s/@NEED_GB@/$need_gb/g" -e 's/$/\r/'; } > "$tmp/README.txt"
rm -rf "$dir"
chmod 755 "$tmp"; mv "$tmp" "$dir"; trap - EXIT
echo "作りました: $dir($(du -sh "$dir" | cut -f1))"
