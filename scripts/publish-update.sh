#!/usr/bin/env bash
# 更新ファイル(.ocapp / .raucb)を、更新サーバー(server/update-server。家の Windows Server など)へ送る。
#   scripts/publish-update.sh --setup              送り先と送信用の合言葉を決める(1 回だけ。管理画面の「つなぎ方と設定」で作る)
#   scripts/publish-update.sh [ファイル ...]       送る(省くと、作業フォルダの updates/ にある、アプリと OS のいちばん新しいもの)
#   scripts/publish-update.sh --enabled            送り先が決めてあれば 0 で終わる(build-os.sh が使う)
#   --workdir <フォルダ>                           build-os.sh の作業フォルダ(既定 ~/opencruise-yocto)
# 送り先を決めておくと、build-os.sh --app-update / --os-update が終わったあとに自動で送る(OPENCRUISE_NO_PUBLISH=1 で 1 回だけ止める)。
# 途中で切れたら続きから送り直す。送っただけでは車に出ない(管理画面で「公開する」を押す)。
# 送り先は <作業フォルダ>/publish.conf に残す(本人だけが読める)。署名を確かめる鍵(app-keys/app-update.pub.pem)も、最初の 1 回だけ渡す。
set -euo pipefail
workdir="${OPENCRUISE_WORKDIR:-$HOME/opencruise-yocto}"
mode=send; files=()
while [ $# -gt 0 ]; do
    case "$1" in
        --setup) mode=setup ;;
        --enabled) mode=enabled ;;
        --workdir) workdir="${2:?--workdir にフォルダを付けてください}"; shift ;;
        -h|--help) sed -n '2,10s/^# \{0,1\}//p' "$0"; exit 0 ;;
        -*) echo "エラー: 知らない指定です: $1" >&2; exit 1 ;;
        *) files+=("$1") ;;
    esac
    shift
done
conf="$workdir/publish.conf"
[ "$mode" = enabled ] && { [ -f "$conf" ]; exit $?; }

if [ "$mode" = setup ]; then
    old="$(sed -n 's/^url=//p' "$conf" 2>/dev/null || true)"
    read -r -p "更新サーバーのアドレス [${old:-http://サーバー名.local:8765}]: " url </dev/tty
    url="${url:-$old}"; url="${url%/}"; url="${url%/admin}"
    case "$url" in http://*|https://*) ;; *) echo "エラー: http:// から入れてください" >&2; exit 1 ;; esac
    read -r -s -p "送信用の合言葉(画面には出ません): " token </dev/tty; echo
    [ -n "$token" ] || { echo "エラー: 合言葉がありません" >&2; exit 1; }
    mkdir -p "$workdir"
    ( umask 077; printf 'url=%s\ntoken=%s\n' "$url" "$token" > "$conf.new" ); mv "$conf.new" "$conf"
fi
[ -f "$conf" ] || { echo "エラー: 送り先がまだありません。先に scripts/publish-update.sh --setup を実行してください" >&2; exit 1; }

if [ "$mode" = send ] && [ "${#files[@]}" -eq 0 ]; then
    for p in 'opencruise-app-*.ocapp' 'opencruise-os-*.raucb'; do
        # shellcheck disable=SC2086
        f="$(cd "$workdir/updates" 2>/dev/null && ls $p 2>/dev/null | sort | tail -n 1 || true)"
        [ -n "$f" ] && files+=("$workdir/updates/$f")
    done
    [ "${#files[@]}" -gt 0 ] || { echo "エラー: $workdir/updates に更新ファイルがありません" >&2; exit 1; }
fi

exec python3 - "$conf" "$workdir/app-keys/app-update.pub.pem" "$mode" ${files[@]+"${files[@]}"} <<'PY'
import hashlib, http.client, json, os, sys, time
from urllib.parse import quote, urlencode, urlsplit
conf, pubkey, mode, files = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
c = dict(line.rstrip("\n").split("=", 1) for line in open(conf, encoding="utf-8") if "=" in line)
base = urlsplit(c["url"])
auth = {"Authorization": "Bearer " + c["token"]}

class Refused(Exception): pass          # やり直しても同じ(合言葉違い・壊れているなど)

def request(method, path, body=None, headers=None, timeout=120):
    kind = http.client.HTTPSConnection if base.scheme == "https" else http.client.HTTPConnection
    con = kind(base.hostname, base.port, timeout=timeout)
    try:
        con.request(method, base.path.rstrip("/") + path, body=body, headers={**auth, **(headers or {})})
        r = con.getresponse()
        raw = r.read()
        try: j = json.loads(raw) if raw else {}
        except ValueError: j = {}
        return r.status, j
    finally:
        con.close()

def die(text): print("エラー: " + text, file=sys.stderr); sys.exit(1)

def say_unreachable(e): die(f"更新サーバーに届きません({c['url']}): {e}")

class Part:
    """offset から後ろを少しずつ読む(進み具合を出しながら送る)"""
    def __init__(self, path, offset, size):
        self.f, self.sent, self.size, self.shown = open(path, "rb"), offset, size, -1
        self.f.seek(offset)
    def read(self, n=-1):
        b = self.f.read(min(n, 1 << 20) if n and n > 0 else 1 << 20)
        self.sent += len(b)
        p = self.sent * 100 // self.size
        if p != self.shown and sys.stdout.isatty(): print(f"\r  送信 {p}%", end="", flush=True)
        self.shown = p
        return b

def send(path):
    name, size = os.path.basename(path), os.path.getsize(path)
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""): h.update(b)
    notes = ""
    side = os.path.splitext(path)[0] + ".json"          # OS の更新のメモ(.ocapp は中の manifest.json に入っている)
    if name.endswith(".raucb") and os.path.isfile(side):
        try: notes = json.load(open(side, encoding="utf-8")).get("notes", "")
        except ValueError: pass
    query = {"size": size, "sha256": h.hexdigest()}
    print(f"送ります: {name}({size / 1048576:.1f} MB)→ {c['url']}")
    retry = 0
    while True:
        try:
            st, j = request("GET", f"/api/upload/{quote(name)}?" + urlencode(query))
            if st != 200: raise Refused(j.get("error") or f"応答 {st}")
            offset = j["offset"]
            if offset: print(f"  続きから送ります({offset * 100 // size}%)")
            st, j = request("PUT", f"/api/upload/{quote(name)}?" + urlencode({**query, "offset": offset, "notes": notes[:2000]}),
                            body=Part(path, offset, size), headers={"Content-Length": str(size - offset), "Content-Type": "application/octet-stream"}, timeout=600)
            if sys.stdout.isatty(): print()
            if st == 200 and j.get("done"):
                sign = {"valid": "署名 OK", "unknown": "署名あり(サーバーに鍵が無く未確認)", "none": "★署名なし", "device": "署名は車が確認"}.get(j.get("signature"), "")
                print(f"  {'もう入っていました' if j.get('already') else '入りました'}({sign})。管理画面で「公開する」を押すと車に出ます: {c['url']}/admin")
                return
            if st < 500 and "offset" not in j: raise Refused(j.get("error") or f"応答 {st}")
            problem = j.get("error") or f"応答 {st}"
        except (OSError, http.client.HTTPException) as e:
            problem = str(e) or type(e).__name__
        retry += 1
        if retry > 10: say_unreachable(problem)
        print(f"  途中で切れました({problem})。{min(30, retry * 3)} 秒後に続きから送ります")
        time.sleep(min(30, retry * 3))

try:
    if mode == "setup":
        st, j = request("GET", "/api/upload/opencruise-os-00000000.raucb?size=1", timeout=15)
        if st != 200:
            os.remove(conf)
            die(j.get("error") or f"更新サーバーの応答が正しくありません({st})")
        print(f"つながりました。送り先を {conf} に書きました。次の --app-update / --os-update から自動で送ります")
    if os.path.isfile(pubkey):
        st, j = request("POST", "/api/upload/public-key", body=json.dumps({"pem": open(pubkey).read()}), headers={"Content-Type": "application/json"}, timeout=30)
        if st >= 300: print("注意: 署名の鍵を登録できませんでした: " + (j.get("error") or str(st)))
    for f in files:
        if not os.path.isfile(f): die(f"ファイルがありません: {f}")
        send(f)
except Refused as e: die(str(e))
except (OSError, http.client.HTTPException) as e: say_unreachable(e)
PY
