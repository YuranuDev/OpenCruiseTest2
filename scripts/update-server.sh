#!/usr/bin/env bash
# アプリの更新ファイル(.ocapp)と OS の更新ファイル(.raucb)を、同じ LAN の車へネット経由で配る
# (設定 > システム > アップデート の「ネットで確認」)。
#   scripts/update-server.sh [フォルダ(既定: ~/opencruise-yocto/updates)] [ポート(既定: 8765)]
#   scripts/update-server.sh --index-only <フォルダ>   index.json を作り直すだけ(make-app-update.sh・build-os.sh --os-update が使う)
# いつも動かしておく・外からも使うなら、更新サーバー(server/update-server。Windows)のほうを使う。
# 車のアプリは、はじめは http://opencruise-dev.local:8765/index.json を読む(設定 > システム > アップデート > 更新サーバー で変えられる)。
#   → アドレスを変えないなら、この PC のホスト名を opencruise-dev にして、mDNS(Linux は avahi-daemon、Windows 10 以降は標準)で名前が見えるようにする。
#   → QEMU などの仮想マシンの中で動かすときは、ポートを外へ転送する(例: -netdev user,...,hostfwd=tcp::8765-:8765)。
#     その場合、名前(opencruise-dev.local)は仮想マシンではなく、外側の PC(Windows など)のホスト名になる。
# index.json: { "app": { "build", "version", "file", "size", "sha256"(.ocapp 全体), "notes" },
#               "os":  { "build", "file", "size", "sha256"(.raucb 全体), "notes" } }(それぞれいちばん新しいビルド)
# OS の更新ファイルは opencruise-os-<ビルド番号>.raucb(build-os.sh --os-update が作る)。メモは隣の同じ名前の .json
set -euo pipefail
index_only=0
[ "${1:-}" = "--index-only" ] && { index_only=1; shift; }
dir="${1:-$HOME/opencruise-yocto/updates}"
port="${2:-8765}"
[ -d "$dir" ] || { echo "エラー: フォルダがありません: $dir(先に scripts/build-os.sh --app-update か --os-update)" >&2; exit 1; }

python3 - "$dir" <<'PY'
import json, sys, os, glob, hashlib, tarfile, re
d = sys.argv[1]
def sha256(f):
    h = hashlib.sha256()
    with open(f, "rb") as fp:
        for chunk in iter(lambda: fp.read(1 << 20), b""): h.update(chunk)
    return h.hexdigest()
files = sorted(glob.glob(os.path.join(d, "opencruise-app-*.ocapp")))
best = None
for f in files:
    try:
        with tarfile.open(f) as t:
            m = json.load(t.extractfile("manifest.json"))
    except Exception as e:
        print("読めない更新ファイル:", f, e); continue
    if best is None or m.get("build", "") > best[1].get("build", ""):
        best = (f, m)
index = {}
if best:
    f, m = best
    index["app"] = {"build": m.get("build"), "version": m.get("version"), "file": os.path.basename(f),
                    "size": os.path.getsize(f), "sha256": sha256(f), "notes": m.get("notes", "")}
# OS の更新ファイル(ビルド番号は名前から。いちばん新しいもの)
osfiles = []
for f in glob.glob(os.path.join(d, "opencruise-os-*.raucb")):
    mm = re.match(r"^opencruise-os-([0-9]{8,20})\.raucb$", os.path.basename(f))
    if mm: osfiles.append((mm.group(1), f))
if osfiles:
    build, f = max(osfiles)
    notes = ""
    side = f[:-len(".raucb")] + ".json"
    if os.path.isfile(side):
        try: notes = json.load(open(side, encoding="utf-8")).get("notes", "")
        except Exception as e: print("読めないメモ:", side, e)
    index["os"] = {"build": build, "file": os.path.basename(f), "size": os.path.getsize(f),
                   "sha256": sha256(f), "notes": notes}
json.dump(index, open(os.path.join(d, "index.json"), "w"), ensure_ascii=False, indent=2)
print("index.json: アプリ", index.get("app", {}).get("file", "(なし)"), "/ OS", index.get("os", {}).get("file", "(なし)"))

PY
[ "$index_only" -eq 1 ] && exit 0

echo "配っています: http://$(hostname).local:$port/  (フォルダ: $dir、止めるときは Ctrl+C)"
[ "$(hostname)" = opencruise-dev ] || echo "注意: ホスト名が opencruise-dev ではありません。車からは http://opencruise-dev.local:$port を探します"
exec python3 -m http.server "$port" --directory "$dir"
