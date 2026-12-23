#!/usr/bin/env bash
# アプリだけのインストーラーのフォルダを作る(対象の PC の Ubuntu / Debian は残し、ビルド済みのアプリを入れる)。
#   scripts/make-app-installer.sh [オプション] [出力フォルダ(既定: build/installer)]
#     --no-build   ビルドせず、今ある build/ のアプリを使う
#     --no-debs    必要なパッケージ(deb)を入れない(フォルダは小さくなるが、対象の PC でネットが要る)
#
# できるもの: <出力フォルダ>/opencruise-app-installer-<日時>/
#   install.sh       対象の PC で  sudo bash install.sh  とすると入る(scripts/installer/app-install.sh)
#   app.tar.gz       /opt/opencruise に入るもの(アプリ・aasdk・フォント・効果音・scripts/)。
#                    FAT32 の USB メモリや Windows でコピーしても権限やリンクが壊れないよう、1 つにまとめてある
#   debs/            必要なパッケージ(依存するものも全部)。ネットにつながない PC でも入る
#   info             作った PC の OS・パッケージの一覧・sha256
#   README.txt       使い方
# ライブラリの版が違うと動かないので、対象の PC は、これを実行した PC と同じ OS の版(例: Ubuntu 24.04)にする。
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
BUILD="$REPO/build"; DO_BUILD=1; DEBS=1; OUT=""
die() { echo "エラー: $*" >&2; exit 1; }
while [ $# -gt 0 ]; do
    case "$1" in
        --no-build) DO_BUILD=0; shift ;;
        --no-debs) DEBS=0; shift ;;
        --build-dir) BUILD="$(readlink -f "${2:?}")"; shift 2 ;;   # 確認用(ふつうは要らない)
        -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "不明なオプション: $1(--help で使い方)" ;;
        *) OUT="$1"; shift ;;
    esac
done
OUT="${OUT:-$REPO/build/installer}"
command -v apt-get >/dev/null && command -v dpkg >/dev/null || die "Ubuntu / Debian の PC で実行してください"
[ "$DEBS" = 0 ] || command -v dpkg-scanpackages >/dev/null || die "dpkg-scanpackages がありません(sudo apt install dpkg-dev)"

# ---- 1. ビルド(ライブラリの場所を相対パスで覚えさせて、別の場所へ移しても動くようにする) ----
if [ "$DO_BUILD" = 1 ]; then
    cmake -S "$REPO" -B "$BUILD" -DCMAKE_BUILD_TYPE=Release -DCMAKE_BUILD_RPATH_USE_ORIGIN=ON
    cmake --build "$BUILD" --parallel
fi
APP="$BUILD/app/opencruise"
[ -x "$APP" ] || die "アプリがビルドされていません: $APP"

mkdir -p "$OUT"
stamp="$(date +%Y%m%d%H%M%S)"
dir="$OUT/opencruise-app-installer-$stamp"
tmp="$(mktemp -d "$OUT/.app-installer.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
root="$tmp/stage/opencruise"

# ---- 2. /opt/opencruise の中身(リポジトリと同じ並びにして、scripts/install.sh をそのまま使えるようにする) ----
mkdir -p "$root/build/app" "$tmp/out"
install -m 755 "$APP" "$root/build/app/opencruise"
cp -r "$BUILD/app/fonts" "$BUILD/app/sounds" "$root/build/app/"
if ls "$BUILD"/aasdk/lib/*.so.* >/dev/null 2>&1; then
    mkdir -p "$root/build/aasdk/lib"; cp -P "$BUILD"/aasdk/lib/*.so.* "$root/build/aasdk/lib/"
fi
find "$root/build" -type f \( -name opencruise -o -name '*.so.*' \) -exec strip --strip-unneeded {} +
tar -C "$REPO" --exclude=__pycache__ --exclude=scripts/installer -cf - scripts | tar -C "$root" -xf -
# Windows の git で取り出したリポジトリ(改行が CRLF)から作っても動くよう、改行を LF にそろえる
find "$root/scripts" -type f ! -name '*.tplg' -exec sed -i 's/\r$//' {} +
find "$root/scripts" -name '*.sh' -exec chmod 755 {} +
for f in LICENSE THIRD-PARTY-NOTICES.md; do [ -f "$REPO/$f" ] && cp "$REPO/$f" "$root/"; done
touch "$root/PREBUILT"   # ビルド済みの印(scripts/install.sh が「パッケージ」「ビルド」を出さない)
missing="$(ldd "$root/build/app/opencruise" | awk '/not found/ { print $1 }' | xargs)"
[ -z "$missing" ] || die "移した先でライブラリが見つかりません: $missing(--no-build を付けずに作り直してください)"
if ldd "$root/build/app/opencruise" | grep -F "$BUILD/" >/dev/null; then
    die "アプリがビルドした場所のライブラリを見ています(--no-build を付けずに作り直してください)"
fi

# ---- 3. 実行に要るパッケージ ----
# リンクしているライブラリは、それを持っているパッケージを調べる。実行時に読むもの(QML・Qt と GStreamer のプラグイン)は書いておく
pkg_of() { dpkg -S "$1" 2>/dev/null || dpkg -S "/usr$1" 2>/dev/null || dpkg -S "${1#/usr}" 2>/dev/null; }
linked="$({ ldd "$root/build/app/opencruise"; for l in "$root"/build/aasdk/lib/*.so.*; do [ -f "$l" ] && ldd "$l"; done; } \
          | awk '/=> \// { print $3 }' | sort -u | while read -r l; do
              case "$l" in "$root"/*) continue ;; esac
              p="$(pkg_of "$(readlink -e "$(dirname "$l")")/$(basename "$l")" | head -n 1 | sed 's/:.*//' || true)"
              if [ -n "$p" ]; then echo "$p"; else echo "注意: パッケージのものではないライブラリ: $l(対象の PC に無いと、入れるときに止まります)" >&2; fi
          done | sort -u)"
extra="qt6-qpa-plugins qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts
qml6-module-qtquick-window qml6-module-qtquick-templates qml6-module-qtquick-shapes qml6-module-qtquick-effects
qml6-module-qtqml qml6-module-qtqml-workerscript qml6-module-qtmultimedia qml6-module-qt5compat-graphicaleffects
gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-alsa
libgl1-mesa-dri libegl1 libgles2
fonts-noto-cjk alsa-utils alsa-ucm-conf firmware-sof-signed v4l-utils pciutils usbutils power-profiles-daemon libinput-tools polkitd pkexec udev whiptail
sudo python3 plymouth plymouth-themes initramfs-tools"
pkgs=""
for p in $linked $extra; do
    if apt-cache show "$p" >/dev/null 2>&1; then pkgs="$pkgs $p"; else echo "・この OS に無いので飛ばします: $p"; fi
done
pkgs="$(echo $pkgs | xargs -n1 | sort -u | xargs)"

if [ "$DEBS" = 1 ]; then
    echo "必要なパッケージを集めています(依存するものも全部。数百 MB)"
    mkdir -p "$tmp/out/debs/partial" "$tmp/apt"; : > "$tmp/apt/status"
    # 何も入っていない PC のつもりで計算すると、対象の PC に何が入っていても足りる
    # shellcheck disable=SC2086
    apt-get -q -y --no-install-recommends --download-only -o Dir::State::status="$tmp/apt/status" \
        -o Dir::Cache::archives="$tmp/out/debs" -o Dir::Cache::pkgcache="" -o Dir::Cache::srcpkgcache="" \
        -o Debug::NoLocking=1 -o APT::Sandbox::User="$(id -un)" install $pkgs > "$tmp/apt/log" 2>&1 \
        || { tail -n 20 "$tmp/apt/log" >&2; die "パッケージを集められませんでした(sudo apt update をしてから、もう一度)"; }
    rm -rf "$tmp/out/debs/partial" "$tmp/out/debs/lock"
    ( cd "$tmp/out/debs" && dpkg-scanpackages --multiversion . /dev/null > Packages 2>/dev/null )
    [ -s "$tmp/out/debs/Packages" ] || die "パッケージの一覧を作れませんでした"
fi

# ---- 4. まとめる ----
tar -C "$tmp/stage" --owner=0 --group=0 -czf "$tmp/out/app.tar.gz" opencruise
tr -d '\r' < "$HERE/installer/app-install.sh" > "$tmp/out/install.sh"; chmod 755 "$tmp/out/install.sh"
os="$(. /etc/os-release; echo "$ID $VERSION_ID")"
{
    echo "created=$stamp"
    echo "commit=$(git -C "$REPO" log -1 --format='%h %s' 2>/dev/null || true)"
    echo "os=$os"
    echo "arch=$(dpkg --print-architecture)"
    echo "app_sha256=$(sha256sum < "$tmp/out/app.tar.gz" | cut -d' ' -f1)"
    echo "packages=$pkgs"
} > "$tmp/out/info"
{ printf '\xef\xbb\xbf'; tr -d '\r' < "$HERE/installer/app-README.txt" | sed -e "s/@OS@/$os/g" -e 's/$/\r/'; } > "$tmp/out/README.txt"
chmod 755 "$tmp/out"; mv "$tmp/out" "$dir"
echo "作りました: $dir($(du -sh "$dir" | cut -f1))"
echo "このフォルダを対象の PC($os)へコピーして、そこで: sudo bash install.sh"
