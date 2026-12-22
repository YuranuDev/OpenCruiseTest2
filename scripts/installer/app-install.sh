#!/bin/bash
# OpenCruise のアプリを、この PC の Ubuntu / Debian に入れる(アプリのインストーラーのフォルダの install.sh)。
#   sudo bash install.sh                入れる(もう一度実行すると、新しいアプリに入れ替える)
#   sudo bash install.sh --yes          質問せず、おすすめの設定で入れる
#   sudo bash install.sh --check        権限などの状態を確かめるだけ(入れたあとに)
#   sudo bash install.sh --uninstall    設定を外し、アプリを消す(ユーザーの設定・録画は残す)
#   --user <名前>                        アプリを動かすユーザー(既定: sudo したユーザー)
#
# 行うこと: 必要なパッケージを入れる → アプリを /opt/opencruise に置く → scripts/install.sh(権限・タッチパネル・音・
# 起動画面と自動起動のウィザード)を動かす。この PC でのビルドは要らない。
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST=/opt/opencruise
die() { echo "エラー: $*" >&2; exit 1; }
info_get() { sed -n "s/^$1=//p" "$HERE/info" | tr -d '\r' | head -n 1; }

MODE=install; YES=0; ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --yes|-y) YES=1; ARGS+=("$1"); shift ;;
        --check|--uninstall) MODE="${1#--}"; shift ;;
        --user) [ -n "${2:-}" ] || die "--user にユーザーの名前を指定してください"; ARGS+=("$1" "$2"); shift 2 ;;
        --no-tui) ARGS+=("$1"); shift ;;
        -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "不明なオプション: $1(--help で使い方)" ;;
    esac
done
[ "$(id -u)" -eq 0 ] || die "sudo で実行してください: sudo bash $0"
case " ${ARGS[*]:-} " in *" --user "*) ;; *) [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ] || die "アプリを動かすユーザーを --user で指定してください(root 以外)" ;; esac

if [ "$MODE" != install ]; then
    [ -x "$DEST/scripts/install.sh" ] || die "OpenCruise は入っていません($DEST)"
    bash "$DEST/scripts/install.sh" "--$MODE" "${ARGS[@]}"; rc=$?
    if [ "$MODE" = uninstall ] && [ "$rc" -eq 0 ]; then
        if [ -f /etc/systemd/system/opencruise.service ]; then
            echo "自動起動が残っているので、アプリ($DEST)は消しませんでした。消すときは、もう一度実行して「起動画面と自動起動」も外してください"
        else rm -rf "$DEST"; echo "アプリを消しました: $DEST"; fi
    fi
    exit "$rc"
fi

# ---- 1. 確かめる(まだ何も変えない) ----
for f in info app.tar.gz; do [ -f "$HERE/$f" ] || die "$f がありません。フォルダを丸ごとコピーしてください"; done
[ "$(dpkg --print-architecture 2>/dev/null)" = "$(info_get arch)" ] || die "この PC には入れられません($(info_get arch) の Ubuntu / Debian 用です)"
[ "$(sha256sum < "$HERE/app.tar.gz" | cut -d' ' -f1)" = "$(info_get app_sha256)" ] || die "app.tar.gz が壊れています。フォルダをコピーし直してください"
now="$(. /etc/os-release; echo "$ID $VERSION_ID")"
[ "$now" = "$(info_get os)" ] || die "OS の版が違います(このフォルダ: $(info_get os)、この PC: $now)。ライブラリの版が合わず動かないので、同じ版の OS で scripts/make-app-installer.sh を実行して作り直してください"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" "$DEST.new"' EXIT

# ---- 2. パッケージ ----
echo "■ 必要なパッケージ"
export DEBIAN_FRONTEND=noninteractive
APT=(-q -y --no-install-recommends)
if [ -s "$HERE/debs/Packages" ]; then
    # フォルダの中の deb だけを使う(ネットは要らない)。もう入っているものは、そのまま
    ln -s "$HERE/debs" "$TMP/debs"; mkdir -p "$TMP/lists/partial"
    echo "deb [trusted=yes] file:$TMP/debs ./" > "$TMP/sources.list"
    APT+=(-o "Dir::Etc::sourcelist=$TMP/sources.list" -o Dir::Etc::sourceparts=/dev/null -o "Dir::State::lists=$TMP/lists" -o APT::Sandbox::User=root)
fi
apt-get "${APT[@]}" update || die "パッケージの一覧を読めませんでした(ネットワークを確認)"
# shellcheck disable=SC2046
apt-get "${APT[@]}" install $(info_get packages) || die "パッケージを入れられませんでした(上のエラーを確認)"

# ---- 3. アプリ(新しいものを横に作ってから入れ替える) ----
echo; echo "■ アプリを置きます: $DEST"
rm -rf "$DEST.new"; mkdir -p "$DEST.new"
tar -C "$DEST.new" --strip-components=1 --no-same-owner -xzf "$HERE/app.tar.gz" || die "アプリを展開できませんでした(空き容量を確認)"
missing="$(ldd "$DEST.new/build/app/opencruise" | awk '/not found/ { print $1 }' | xargs)"
[ -z "$missing" ] || die "足りないライブラリがあります: $missing"
was_running=0; systemctl is-active --quiet opencruise.service 2>/dev/null && was_running=1
[ "$was_running" = 1 ] && systemctl stop opencruise.service
rm -rf "$DEST.old"; [ -d "$DEST" ] && mv "$DEST" "$DEST.old"
mv "$DEST.new" "$DEST" && rm -rf "$DEST.old"
echo "  ✔ 置きました($(info_get created) $(info_get commit))"

# ---- 4. 権限・自動起動など ----
if [ -f /etc/systemd/system/opencruise.service ] && [ "$YES" = 0 ]; then
    echo
    read -r -p "アプリを入れ替えました。権限・自動起動などの設定もやり直しますか? [y/N] " a </dev/tty || a=""
    case "$a" in [Yy]*) ;; *) [ "$was_running" = 1 ] && systemctl start opencruise.service; echo "終わりました"; exit 0 ;; esac
fi
bash "$DEST/scripts/install.sh" "${ARGS[@]}"
