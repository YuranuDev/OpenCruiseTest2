#!/bin/sh
# 機種ごとの音の設定(opencruise-hwsetup)を入れる・外す。
#   sudo sh scripts/hwsetup/install.sh               この PC に入れる(Ubuntu / Debian。scripts/install.sh から呼ぶ)
#   sudo sh scripts/hwsetup/install.sh --uninstall   外す
#   sh scripts/hwsetup/install.sh --root <フォルダ>   OS のイメージを作るとき(Yocto の opencruise レシピ)。ファイルを置くだけ
# OS のもとのファイルは書き換えない: ファームウェアの直した版は /lib/firmware/updates(カーネルがこちらを先に見る)に置き、
# UCM は起動のたびに /run で合わせる。
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT=""; MODE=install
while [ $# -gt 0 ]; do
    case "$1" in
        --root) ROOT="${2:?}"; shift 2 ;;
        --uninstall) MODE=uninstall; shift ;;
        *) echo "不明なオプション: $1" >&2; exit 2 ;;
    esac
done
LIST=/etc/opencruise/hwsetup.files
SERVICES="opencruise-hwsetup.service opencruise-hwsetup-report.service"

if [ -z "$ROOT" ]; then
    [ "$(id -u)" -eq 0 ] || { echo "sudo で実行してください" >&2; exit 1; }
    # 前に入れたもの(と、外すとき)を消す。自分で置いたファイルだけを消す
    if [ -f "$LIST" ]; then
        # shellcheck disable=SC2086
        systemctl disable $SERVICES >/dev/null 2>&1 || true
        while IFS= read -r old; do rm -f "$old"; done < "$LIST"
        rm -rf /usr/share/opencruise/hwsetup; rm -f "$LIST" /run/modprobe.d/opencruise-hw.conf
    fi
    if [ "$MODE" = uninstall ]; then
        systemctl daemon-reload || true; udevadm control --reload-rules || true
        exit 0
    fi
    UNITS=/etc/systemd/system; RULES=/etc/udev/rules.d
    mkdir -p "$(dirname "$LIST")"; : > "$LIST"
else
    UNITS=/usr/lib/systemd/system; RULES=/usr/lib/udev/rules.d
fi

put() {   # put モード 元 先(改行は LF にそろえる。Windows で取り出したリポジトリから作っても動くように)
    mkdir -p "$ROOT$(dirname "$3")"
    case "$2" in *.tplg) cp "$2" "$ROOT$3" ;; *) tr -d '\r' < "$2" > "$ROOT$3" ;; esac
    chmod "$1" "$ROOT$3"
    [ -n "$ROOT" ] || echo "$3" >> "$LIST"
}
put 755 "$HERE/opencruise-hwsetup" /usr/libexec/opencruise-hwsetup
for u in opencruise-hwsetup.service opencruise-hwsetup-report.service opencruise-hwsetup-audio@.service; do put 644 "$HERE/$u" "$UNITS/$u"; done
put 644 "$HERE/92-opencruise-hwsetup.rules" "$RULES/92-opencruise-hwsetup.rules"
put 644 "$HERE/LICENSE" /usr/share/opencruise/hwsetup/LICENSE
(cd "$HERE" && find ucm2 -type f) | while IFS= read -r f; do put 644 "$HERE/$f" "/usr/share/opencruise/hwsetup/$f"; done
(cd "$HERE" && find firmware -type f) | while IFS= read -r f; do put 644 "$HERE/$f" "/usr/lib/firmware/updates/${f#firmware/}"; done

# Raptor Lake の機種は、Alder Lake のトポロジを「rpl」の名前で探す。ここで入れた直した版にも、その名前のリンクを付ける
D=/usr/lib/firmware/updates/intel/sof-tplg
ln -sf sof-adl-rt1019-rt5682.tplg "$ROOT$D/sof-rpl-rt1019-rt5682.tplg"
[ -n "$ROOT" ] || echo "$D/sof-rpl-rt1019-rt5682.tplg" >> "$LIST"

[ -z "$ROOT" ] || exit 0

# 残りの「rpl」の名前のリンク。配布版には無い(OS のイメージでは sof-bin レシピが作る)
link() {   # link もとの名前 新しい名前
    for x in "" .xz .zst; do
        [ -e "/lib/firmware/intel/sof-tplg/$1.tplg$x" ] || continue
        for y in "" .xz .zst; do [ ! -e "/lib/firmware/intel/sof-tplg/$2.tplg$y" ] || return 0; done
        mkdir -p "$D"; ln -sf "/lib/firmware/intel/sof-tplg/$1.tplg$x" "$D/$2.tplg$x"; echo "$D/$2.tplg$x" >> "$LIST"; return 0
    done
}
link sof-adl-max98360a-rt5682 sof-adl-max98360a-cs42l42
for t in /lib/firmware/intel/sof-tplg/sof-adl-*.tplg*; do
    [ -e "$t" ] || continue
    b="${t##*/sof-adl-}"; b="${b%%.tplg*}"; [ "$b" = rt1019-rt5682 ] || link "sof-adl-$b" "sof-rpl-$b"
done
systemctl daemon-reload
udevadm control --reload-rules
# shellcheck disable=SC2086
systemctl enable $SERVICES >/dev/null 2>&1
