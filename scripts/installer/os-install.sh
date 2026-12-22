#!/bin/sh
# OpenCruise 専用 OS を、この PC の内蔵ディスクへ入れる(OS インストーラーのフォルダの install.sh)。
# scripts/make-os-installer.sh がフォルダに入れる。2 通りの使い方がある:
#   1. フォルダの中身を FAT32 の USB メモリへコピーして、そこから PC を起動する
#      → 小さな起動環境(opencruise-installer-initramfs)の /init が、この install.sh を実行する
#   2. ほかの Linux(ライブ USB など)で動いている PC で、フォルダの中から  sudo ./install.sh
#
#   ./install.sh                         ディスクを選んで、確認してから書く
#   ./install.sh --list                  書き込めるディスクの一覧を出すだけ(何も変えない)
#   ./install.sh --disk /dev/sda --yes   質問せずに書く(【注意】そのディスクの中身は消える)
#
# 選んだディスクの中身はすべて消える。このフォルダが入っているディスク・今動いている OS のディスク・
# 使用中(マウント中)のディスクは、選べないようにしている。
# 起動環境は busybox の sh なので、POSIX sh の範囲で書く。Linux の画面(tty)は日本語を出せないので、そこでは英語で出す。
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
DATA="$HERE/opencruise-os"
MANIFEST="$DATA/manifest"
INSTALLER_BOOT="${OPENCRUISE_INSTALLER_BOOT:-0}"   # 起動環境の /init から呼ばれたとき 1
SRC_DISK_HINT="${OPENCRUISE_INSTALLER_DISK:-}"      # そのときの、USB メモリのディスク名(sdb など)

JA=1
{ [ "$INSTALLER_BOOT" = 1 ] || [ "${TERM:-linux}" = linux ]; } && JA=0
t() { if [ "$JA" = 1 ]; then printf '%s\n' "$1"; else printf '%s\n' "$2"; fi; }
die() { echo; t "エラー: $1" "ERROR: $2"; exit 1; }

DISK=""; YES=0; LIST=0
while [ $# -gt 0 ]; do
    case "$1" in
        --disk) DISK="${2:-}"; [ -n "$DISK" ] || die "--disk にディスクを指定してください" "--disk needs a device"; shift 2 ;;
        --yes) YES=1; shift ;;
        --list) LIST=1; shift ;;
        -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "不明なオプション: $1(--help で使い方)" "unknown option: $1 (see --help)" ;;
    esac
done
[ "$YES" = 0 ] || [ -n "$DISK" ] || die "--yes には --disk も要ります" "--yes requires --disk"

# ---------------------------------------------------------------- 準備
[ "$(id -u)" -eq 0 ] || die "sudo で実行してください: sudo $0" "run this as root: sudo $0"
[ "$(uname -m)" = x86_64 ] || die "x86_64 の PC 用です" "this installer is for x86_64 PCs"
for c in lsblk blkid sfdisk blockdev partx zstd dd sha256sum e2fsck resize2fs awk; do
    command -v "$c" >/dev/null 2>&1 || die "$c がありません(Ubuntu / Debian: sudo apt install util-linux fdisk zstd e2fsprogs)" "$c is missing"
done
[ -f "$MANIFEST" ] || die "$MANIFEST がありません。フォルダを丸ごとコピーしてください" "$MANIFEST is missing; copy the whole folder"
mf() { sed -n "s/^$1=//p" "$MANIFEST" | tr -d '\r' | head -n 1; }
IMAGE="$DATA/$(mf image)"; IMAGE_SHA="$(mf image_sha256)"; RAW_SIZE="$(mf raw_size)"; RAW_SHA="$(mf raw_sha256)"; BUILD="$(mf build)"
case "$RAW_SIZE" in ''|*[!0-9]*) die "manifest が壊れています" "the manifest is broken" ;; esac
[ -f "$IMAGE" ] || die "OS のイメージがありません: $IMAGE" "OS image not found: $IMAGE"

gb() { awk -v b="$1" 'BEGIN { printf "%.1f GB", b / 1000000000 }'; }

# あるブロックデバイスが乗っている、いちばん下のディスクの名前(LVM・暗号化などは複数出る)
disks_under() { lsblk -nrso NAME,TYPE "$1" 2>/dev/null | awk '$2 == "disk" { print $1 }'; }
# 使わせないディスク: このフォルダのあるディスク・今のルートのディスク・スワップのディスク
PROTECTED="$SRC_DISK_HINT"
for path in "$HERE" / /boot /home; do
    src="$(df -P "$path" 2>/dev/null | awk 'NR == 2 { print $1 }')"
    case "$src" in /dev/*) PROTECTED="$PROTECTED $(disks_under "$src" | tr '\n' ' ')" ;; esac
done
for src in $(awk 'NR > 1 { print $1 }' /proc/swaps 2>/dev/null); do
    case "$src" in /dev/zram*) ;; /dev/*) PROTECTED="$PROTECTED $(disks_under "$src" | tr '\n' ' ')" ;; esac
done

# なぜ選べないか(選べるなら空)
why_not() {   # why_not ディスク名
    case " $PROTECTED " in *" $1 "*) t "使用中(このフォルダか、今動いている OS のディスク)" "in use (this installer or the running OS)"; return ;; esac
    [ "$(cat "/sys/block/$1/ro" 2>/dev/null)" = 0 ] || { t "書き込み禁止" "read-only"; return; }
    [ "$(blockdev --getsize64 "/dev/$1" 2>/dev/null || echo 0)" -ge "$RAW_SIZE" ] || { t "小さすぎる($(gb "$RAW_SIZE") 以上が必要)" "too small (needs $(gb "$RAW_SIZE"))"; return; }
    [ -z "$(lsblk -nro MOUNTPOINT "/dev/$1" 2>/dev/null | tr -d ' \n')" ] || { t "使用中(マウントされている)" "in use (mounted)"; return; }
}
candidates() { lsblk -dnro NAME,TYPE | awk '$2 == "disk" && $1 !~ /^(zram|ram|loop|fd|sr|nbd|mtdblock)/ && $1 !~ /boot[01]$|rpmb$/ { print $1 }'; }
describe() {   # describe ディスク名: 1 行の説明
    d_tran="$(lsblk -dnro TRAN "/dev/$1" 2>/dev/null)"
    d_model="$(cat "/sys/block/$1/device/model" 2>/dev/null || cat "/sys/block/$1/device/name" 2>/dev/null)"
    printf '%-9s %10s  %s%s' "$1" "$(gb "$(blockdev --getsize64 "/dev/$1" 2>/dev/null || echo 0)")" \
        "$(echo "${d_model:-?}" | sed 's/ *$//')" "${d_tran:+ ($d_tran)}"
}
contents() {   # いまの中身(パーティションの大きさ・種類・名前。消してよいディスクかを見分けるため)
    c_n=0
    for c_p in $(lsblk -nro NAME,TYPE "/dev/$1" 2>/dev/null | awk '$2 == "part" { print $1 }' | head -n 8); do
        c_n=$((c_n + 1))
        printf '        %-11s %10s  %s  %s %s\n' "$c_p" "$(gb "$(blockdev --getsize64 "/dev/$c_p" 2>/dev/null || echo 0)")" \
            "$(blkid -s TYPE -o value "/dev/$c_p" 2>/dev/null)" "$(blkid -s LABEL -o value "/dev/$c_p" 2>/dev/null)" \
            "$(sed -n 's/^PARTNAME=//p' "/sys/class/block/$c_p/uevent" 2>/dev/null)"
    done
    [ "$c_n" -gt 0 ] || t "        (パーティションなし)" "        (no partitions)"
}

show_disks() {   # 選べるものに番号を付けて出し、CHOICES に入れる
    CHOICES=""; n=0
    for d in $(candidates); do
        w="$(why_not "$d")"
        if [ -z "$w" ]; then n=$((n + 1)); CHOICES="$CHOICES $d"; echo "  $n) $(describe "$d")"; contents "$d"
        else echo "  -) $(describe "$d")"; echo "        $w"; fi
    done
    [ "$n" -gt 0 ]
}

echo
echo "=================================================="
t "  OpenCruise OS インストーラー(ビルド $BUILD)" "  OpenCruise OS installer (build $BUILD)"
echo "=================================================="
echo
t "この PC のディスク:" "Disks in this PC:"
if ! show_disks; then
    [ "$LIST" = 1 ] && exit 0
    die "書き込めるディスクがありません" "no disk can be used"
fi
[ "$LIST" = 1 ] && exit 0
if [ ! -d /sys/firmware/efi ]; then
    echo
    t "注意: 今は UEFI で起動していません。この OS は UEFI でだけ起動します(BIOS の設定で UEFI 起動にしてください)。" \
      "NOTE: this PC was not booted in UEFI mode. The installed OS boots only in UEFI mode (change it in the BIOS setup)."
fi

# ---------------------------------------------------------------- ディスクを選ぶ・確認
if [ -n "$DISK" ]; then
    DISK="$(basename "$(readlink -f "$DISK")")"
    case " $CHOICES " in *" $DISK "*) ;; *) die "$DISK には書き込めません(上の一覧で番号が付いたディスクだけ)" "$DISK cannot be used (only the numbered disks above)" ;; esac
else
    while :; do
        echo
        t "入れるディスクの番号を入力してください(やめるときは q):" "Type the number of the disk to install to (q to quit):"
        printf '> '; read -r a || exit 1
        case "$a" in q|Q) t "やめました(何も変えていません)" "Cancelled. Nothing was changed."; exit 3 ;; ''|*[!0-9]*) continue ;; esac
        # shellcheck disable=SC2086
        DISK="$(echo $CHOICES | awk -v n="$a" '{ print $n }')"
        [ "$a" -ge 1 ] && [ -n "$DISK" ] && [ "$(echo "$DISK" | wc -w)" = 1 ] && break
    done
fi
DEV="/dev/$DISK"
if [ "$YES" = 0 ]; then
    echo
    t "【警告】次のディスクの中身は、すべて消えます(元に戻せません):" "WARNING: EVERYTHING on this disk will be erased. This cannot be undone:"
    echo "     $(describe "$DISK")"; contents "$DISK"
    echo
    t "続けるなら、ディスクの名前 $DISK を入力してください(ほかを入力するとやめます):" \
      "To continue, type the disk name  $DISK  (anything else cancels):"
    printf '> '; read -r a || exit 1
    [ "$a" = "$DISK" ] || { t "やめました(何も変えていません)" "Cancelled. Nothing was changed."; exit 3; }
fi

# ---------------------------------------------------------------- 進み具合つきの読み書き
sectors() { awk -v f="$2" '{ print $f }' "/sys/block/$1/stat"; }   # 3 = 読んだ / 7 = 書いたセクター数
# progress ディスク名 列 合計バイト PID: PID が終わるまで % を出す
progress() {
    p_from="$(sectors "$1" "$2")"
    while kill -0 "$4" 2>/dev/null; do
        p_now="$(sectors "$1" "$2")"
        printf '\r    %3d %%' "$(awk -v a="$p_from" -v b="$p_now" -v s="$3" 'BEGIN { p = (b - a) * 512 * 100 / s; if (p > 99) p = 99; printf "%d", p }')"
        sleep 1
    done
    printf '\r'
}
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM

# ---------------------------------------------------------------- 1. 元のファイルを確かめる(まだ何も消していない)
echo
t "[1/4] OS のファイルが壊れていないか確かめています" "[1/4] Checking the OS file"
[ "$(sha256sum < "$IMAGE" | awk '{ print $1 }')" = "$IMAGE_SHA" ] \
    || die "OS のファイルが壊れています。フォルダをコピーし直してください(ディスクはまだ変えていません)" \
           "the OS file is damaged. Copy the folder again (the disk has not been changed)"
zstd -tq "$IMAGE" || die "OS のファイルを展開できません(ディスクはまだ変えていません)" "cannot unpack the OS file (the disk has not been changed)"


# ---------------------------------------------------------------- 2. 書く
t "[2/4] $DEV に書き込んでいます(数分かかります。電源を切らないでください)" "[2/4] Writing to $DEV (takes a few minutes, do not power off)"
( { zstd -dcq "$IMAGE" || echo fail > "$WORK/zstd"; } | dd of="$DEV" bs=4M iflag=fullblock conv=fsync 2> "$WORK/dd" || echo fail > "$WORK/write" ) &
progress "$DISK" 7 "$RAW_SIZE" $!
wait
if [ -e "$WORK/zstd" ] || [ -e "$WORK/write" ]; then
    cat "$WORK/dd"
    die "書き込めませんでした。ディスクか USB メモリの故障が考えられます。このディスクは今は起動できません" \
        "writing failed (bad disk or USB stick?). This disk is not bootable now"
fi

t "[3/4] 正しく書けたか読み直しています" "[3/4] Verifying"
sync; blockdev --flushbufs "$DEV"; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
( head -c "$RAW_SIZE" "$DEV" | sha256sum | awk '{ print $1 }' > "$WORK/sha" ) &
progress "$DISK" 3 "$RAW_SIZE" $!
wait
[ "$(cat "$WORK/sha")" = "$RAW_SHA" ] || die "書いた内容が合いません。ディスクの故障が考えられます" "verification failed (bad disk?)"

# ---------------------------------------------------------------- 3. /home をディスクいっぱいに広げる・起動の登録
t "[4/4] 仕上げ(/home をディスクいっぱいに広げ、起動の設定をしています)" "[4/4] Finishing (growing /home, boot entry)"
part() { case "$DISK" in *[0-9]) echo "${DEV}p$1" ;; *) echo "$DEV$1" ;; esac; }
settle() { partx -u "$DEV" >/dev/null 2>&1; blockdev --rereadpt "$DEV" >/dev/null 2>&1; command -v udevadm >/dev/null 2>&1 && udevadm settle 2>/dev/null
           for _ in 1 2 3 4 5 6 7 8 9 10; do [ -b "$(part 4)" ] && return 0; sleep 1; done; return 1; }
grow_home() {
    # イメージは小さいディスク用の GPT なので、控えの表をディスクの末尾へ移してから、4 番目(data = /home)を広げる
    sfdisk --no-reread --no-tell-kernel --relocate gpt-bak-std "$DEV" \
        && echo ', +' | sfdisk --no-reread --no-tell-kernel --force -N 4 "$DEV" \
        && settle || return 1
    e2fsck -fy "$(part 4)"; [ $? -le 1 ] || return 1
    resize2fs "$(part 4)"
}
if ! grow_home > "$WORK/grow" 2>&1; then
    cat "$WORK/grow"
    t "注意: /home を広げられませんでした。OS は動きますが、/home は小さいままです" "NOTE: could not grow /home. The OS works, but /home stays small"
fi
# UEFI の起動の一覧に「OpenCruise」を足す(できなくても、多くの PC は EFI/BOOT/BOOTX64.EFI を自動で見つける)
if [ -d /sys/firmware/efi ] && command -v efibootmgr >/dev/null 2>&1; then
    [ -d /sys/firmware/efi/efivars ] && [ -z "$(ls -A /sys/firmware/efi/efivars 2>/dev/null)" ] && mount -t efivarfs efivarfs /sys/firmware/efi/efivars 2>/dev/null
    for b in $(efibootmgr 2>/dev/null | sed -n 's/^Boot\([0-9A-Fa-f]\{4\}\)\*\{0,1\} OpenCruise\([[:space:]].*\)\{0,1\}$/\1/p'); do efibootmgr -q -b "$b" -B; done
    efibootmgr -q -c -d "$DEV" -p 1 -L OpenCruise -l '\EFI\BOOT\bootx64.efi' > "$WORK/efi" 2>&1 \
        || { cat "$WORK/efi"; t "注意: UEFI の起動の一覧に足せませんでした。起動しないときは、BIOS の設定で $DISK を選んでください" \
                                "NOTE: could not add a UEFI boot entry. If it does not boot, choose $DISK in the BIOS boot menu"; }
fi
sync

echo
echo "=================================================="
t "  入れ終わりました" "  Done. OpenCruise OS is installed."
echo "=================================================="
if [ "$INSTALLER_BOOT" != 1 ]; then
    t "再起動して、$DISK から起動してください(USB メモリは抜いてください)。" "Reboot and boot from $DISK (remove the USB stick)."
fi
exit 0
