#!/usr/bin/env python3
"""OpenCruise ビルド管理の、WSL(Linux)側の仕事。Windows の管理画面(tools/build-manager)が呼ぶ。端末からも使える。

  python3 scripts/build-manager.py find                       リポジトリと作業フォルダの候補
  python3 scripts/build-manager.py info                       今の状態(準備ができているか・答え・git)
  python3 scripts/build-manager.py judge                      アプリの更新で足りるか、OS の更新が要るか
  python3 scripts/build-manager.py build app|os               ビルドして、できたものと記録を残す(build-os.sh を質問なしで呼ぶ)
  python3 scripts/build-manager.py mark os <ビルド番号> <配り方>   「配った」印(usb / publish / car / installer)
  python3 scripts/build-manager.py cancel                     動いているビルドを止める
  sudo python3 scripts/build-manager.py prepare               足りないパッケージなどを入れる(root で)
  共通: --repo <リポジトリ> --workdir <作業フォルダ(既定 ~/opencruise-yocto)>

標準出力の「@@」で始まる行は、管理画面が読む JSON(進み具合と結果)。ほかの行はふつうのログ。

■ 更新の種類の決め方(judge)
  車に入っている OS(最後に配った OS。画面で選び直せる)を作ったときの記録と、今を比べる。
  入れ直し … ディスクの分け方(wks・面の大きさ)・機種・OS の署名の鍵が変わった。更新では入れられない
  OS       … OS にしか入っていないものが変わった。アプリの更新ファイル(.ocapp)で配れるのは /usr/bin/opencruise と
             /usr/share/opencruise だけなので、それ以外(ライブラリ・レシピ・udev・答え・レイヤーの版)は OS の更新が要る
  アプリ   … app/ src/ など、.ocapp に入るものだけが変わった
  なし     … 変わっていない
  基準は下の RULES。新しいフォルダを作ったら、ここに足す(どれにも当たらないものは、アプリとして扱う)。
  アプリをビルドしたあとに、実行ファイルが使うライブラリが車の OS にあるかも確かめる。無ければ OS の更新に切り替える。

記録は <作業フォルダ>/manager/records/<app|os>-<ビルド番号>.json(消しても、次に OS を作れば元どおり判断できる)。
"""
import argparse, base64, hashlib, json, os, pwd, re, shutil, signal, subprocess, sys, tarfile, tempfile, time

# 管理画面とのやり取りの版。受け渡す形を変えたら上げる(tools/build-manager/Wsl.cs も直す)
API = 1

# ============================================================================ 基準
# (パスの形, 種類, 画面に出す名前)。上から順に、最初に当たったもの
RULES = [
    (r".*\.(md|patch|bak|orig)$",                                   "none",      "説明書"),
    (r"yocto/meta-opencruise/files/wic/opencruise-x86\.wks\.in$",   "reinstall", "ディスクの分け方"),
    (r"yocto/meta-opencruise/files/wic/opencruise-grub\.cfg\.in$",  "grub",      "起動メニュー(GRUB)"),
    (r"yocto/meta-opencruise/recipes-bsp/grub/",                    "grub",      "起動メニュー(GRUB)"),
    (r"yocto/meta-opencruise/recipes-core/(opencruise-installer/|images/opencruise-installer)", "installer", "インストーラー"),
    (r"yocto/meta-opencruise/wic/",                                 "none",      "使っていない古いファイル"),
    (r"yocto/meta-opencruise/recipes-opencruise/",                  "os",        "OS に入れるアプリの設定(自動起動・権限など)"),
    (r"yocto/meta-opencruise/files/kernel/",                        "os",        "カーネルの設定"),
    (r"yocto/",                                                     "os",        "OS の構成(レシピ)"),
    (r"scripts/hwsetup/",                                           "os",        "機種ごとの音の設定"),
    (r"scripts/installer/|scripts/make-os-installer\.sh$",          "installer", "インストーラー"),
    (r"scripts/",                                                   "none",      "ビルド用のスクリプト"),
    (r"aasdk/(docs|benchmarks|unit_test|tests?|\.github|\.devcontainer|debian)/", "none", "aasdk の資料"),
    (r"aasdk/",                                                     "os",        "Android Auto の部品(aasdk。OS の側に入る)"),
    (r"app/qml/",                                                   "app",       "画面(QML)"),
    (r"app/resources/",                                             "app",       "フォント・効果音"),
    (r"(app|src)/",                                                 "app",       "アプリのプログラム"),
    (r"coreboot/|CMakeLists\.txt$",                                 "app",       "アプリのプログラム"),
]
WATCH = ["app", "src", "aasdk", "yocto", "scripts", "coreboot", "CMakeLists.txt"]    # 比べる所
APP_PARTS = ("app/", "src/", "aasdk/", "coreboot/", "scripts/hwsetup/", "CMakeLists.txt")  # アプリのレシピが読む所(GitHub から取るとき、そちらを見る)
SKIP_DIRS = {".git", "build", "publish", "bin", "obj", "__pycache__", "node_modules", ".vs", ".vscode", ".idea"}
CONF_NAMES = {"MACHINE": "動かす機械", "TARGET": "作るイメージ", "ROOTFS": "ルートの書き込み", "DEV_MODE": "開発用の機能",
              "AASDK": "Android Auto を含めるか", "TIMEZONE": "タイムゾーン", "PUBLISH": "公開用のビルド"}
REINSTALL_CONF = {"MACHINE"}


def classify(path):
    for pattern, kind, name in RULES:
        if re.match(pattern, path):
            return kind, name
    return "app", "そのほか"


# ============================================================================ 道具
def emit(**event):
    print("@@" + json.dumps(event, ensure_ascii=False), flush=True)

def say(text):
    print(text, flush=True)

class Problem(Exception):
    """画面にそのまま出す失敗の理由"""

def run(cmd, timeout=60, cwd=None, check=False, text=True):
    try:
        r = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL, timeout=timeout,
                           env={**os.environ, "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"})
    except (OSError, subprocess.TimeoutExpired):
        return None if not check else _fail(cmd)
    if check and r.returncode:
        _fail(cmd, r.stderr.decode("utf-8", "replace"))
    if r.returncode:
        return None
    return r.stdout.decode("utf-8", "replace") if text else r.stdout

def _fail(cmd, err=""):
    raise Problem(f"{os.path.basename(cmd[0])} が失敗しました: {err.strip()[-400:]}")

def git(repo, *args, timeout=60, text=True):
    # Windows 側のフォルダ(/mnt/c など)は持ち主が違って見えるので、safe.directory の確認を外す
    return run(["git", "-c", "safe.directory=*", "-C", repo, *args], timeout=timeout, text=text)

def read(path, default=""):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return default

def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".new", "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    os.replace(path + ".new", path)

def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()

def blob_id(data):
    """git の blob と同じ番号。改行(CRLF / LF)の違いは無視する"""
    if b"\0" not in data[:8000]:
        data = data.replace(b"\r\n", b"\n")
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()

def parse_conf(text):
    out = {}
    for line in text.splitlines():
        m = re.match(r"^([A-Z_]+)=(.*)$", line.strip())
        if m:
            out[m[1]] = m[2].strip("'\"")
    return out


# ============================================================================ 今のソース
class Tree:
    """比べる対象のファイルの一覧(パス → 中身の番号)と、中身の読み出し"""
    def __init__(self, files, reader):
        self.files, self.read = files, reader

def local_tree(repo, cache_file=None):
    cache = {}
    if cache_file:
        try: cache = json.loads(read(cache_file) or "{}")
        except ValueError: pass
    files, fresh = {}, {}
    def add(rel):
        full = os.path.join(repo, rel)
        try:
            st = os.stat(full)
            key = f"{st.st_size}:{st.st_mtime_ns}"
            old = cache.get(rel)
            if old and old[0] == key:
                number = old[1]
            else:
                with open(full, "rb") as f:
                    number = blob_id(f.read())
        except OSError:
            return
        files[rel] = number
        fresh[rel] = [key, number]
    for top in WATCH:
        full = os.path.join(repo, top)
        if os.path.isfile(full):
            add(top)
        for base, dirs, names in os.walk(full):
            dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
            for n in names:
                add(os.path.relpath(os.path.join(base, n), repo).replace(os.sep, "/"))
    if cache_file:
        write_json(cache_file, fresh)
    def reader(path):
        try:
            with open(os.path.join(repo, path), "rb") as f:
                return f.read().decode("utf-8", "replace")
        except OSError:
            return ""
    return Tree(files, reader)

def commit_tree(repo, commit):
    out = git(repo, "ls-tree", "-r", "-z", commit, "--", *WATCH, timeout=120)
    if not out:
        return None
    files = {}
    for entry in out.split("\0"):
        if "\t" in entry:
            meta, path = entry.split("\t", 1)
            mode, kind, number = meta.split()
            if kind == "blob" and not set(path.split("/")[:-1]) & SKIP_DIRS:
                files[path] = number
    # 部品の一覧を作るときに読むファイルは、まとめて 1 回で読む(1 つずつ git を呼ぶと、/mnt/c の上では遅い)
    texts = {}
    def reader(path):
        if not texts:
            want = [p for p in files if p.endswith((".qml", "CMakeLists.txt", "opencruise-os.conf")) and not p.startswith("aasdk/")]
            try:
                out = subprocess.run(["git", "-c", "safe.directory=*", "-C", repo, "cat-file", "--batch"], stdout=subprocess.PIPE, timeout=120,
                                     input="".join(files[p] + "\n" for p in want).encode()).stdout
            except (OSError, subprocess.TimeoutExpired):
                out = b""
            at = 0
            for p in want:
                end = out.find(b"\n", at)
                head = out[at:end].split()
                if end < 0 or len(head) != 3: break
                size = int(head[2])
                texts[p] = out[end + 1:end + 1 + size].decode("utf-8", "replace")
                at = end + 2 + size
            texts.setdefault("", "")
        return texts[path] if path in texts else git(repo, "show", f"{commit}:{path}") or ""
    return Tree(files, reader)

def changed(old, new, repo=None):
    """変わったファイル(足した・消した・中身が違う)。old・new は {パス: 番号}"""
    diff = sorted(p for p in set(old) | set(new) if old.get(p) != new.get(p))
    if repo:   # git に CRLF のまま入っているファイルは番号が合わないので、中身の改行をそろえて比べ直す
        keep = []
        for p in diff:
            if p in old and p in new and len(diff) <= 3000:
                data = git(repo, "cat-file", "blob", old[p], text=False)
                if data is not None and blob_id(data) == new[p]:
                    continue
            keep.append(p)
        diff = keep
    return diff

def wanted_parts(tree):
    """ソースが使うと書いている部品: Qt のモジュール・QML のモジュール・そのほかのライブラリ"""
    out = set()
    for path in tree.files:
        if path.startswith("aasdk/"):
            continue
        if path.endswith("CMakeLists.txt") and (path == "CMakeLists.txt" or path.startswith(("app/", "src/"))):
            text = re.sub(r"#.*", "", tree.read(path))
            out |= {"Qt6::" + m for m in re.findall(r"Qt6?::([A-Za-z0-9]+)", text) if not m.endswith("Private")}
            out |= {"pkg:" + m for m in re.findall(r"find_package\(\s*(\w+)", text) if m not in ("Qt6", "QT")}
            for m in re.findall(r"pkg_check_modules\(([^)]*)\)", text):
                out |= {"pkg:" + re.split(r"[<>=]", w)[0] for w in m.split()[1:] if w not in ("REQUIRED", "QUIET", "IMPORTED_TARGET", "GLOBAL")}
        elif path.startswith("app/qml/") and path.endswith(".qml"):
            out |= {"qml:" + m for m in re.findall(r"^\s*import\s+(Qt[\w.]*)", tree.read(path), re.M)}
    return sorted(out)


# ============================================================================ OS の中身(ext4 を、マウントせずに読む)
def debugfs(image, commands):
    exe = shutil.which("debugfs") or ("/usr/sbin/debugfs" if os.path.exists("/usr/sbin/debugfs") else None)
    if not exe:
        return None
    with tempfile.NamedTemporaryFile("w", suffix=".cmd", encoding="utf-8") as f:
        f.write("\n".join(commands) + "\n")
        f.flush()
        return run([exe, "-f", f.name, image], timeout=120)

def list_dirs(image, dirs):
    """{フォルダ: [(名前, フォルダか)]}"""
    out = debugfs(image, [f'ls -p "{d}"' for d in dirs])
    if out is None:
        return None
    result, current = {}, None
    for line in out.splitlines():
        m = re.match(r'^debugfs(?: [\d.]+)?: +ls -p "(.*)"$', line)
        if m:
            current = result.setdefault(m[1], [])
        elif current is not None and line.startswith("/"):
            part = line.split("/")
            if len(part) >= 6 and part[5] not in (".", "..", ""):
                current.append((part[5], part[2].startswith("04")))
    return result

def os_contents(image):
    """車の OS に入っているライブラリの名前と、QML のモジュール。読めなければ None"""
    if not image or not os.path.isfile(image):
        return None
    found = list_dirs(image, ["/usr/lib", "/lib", "/usr/lib64"])
    if not found:
        return None
    libs = sorted({n for items in found.values() for n, _ in items if ".so" in n})
    if not libs:
        return None
    modules, level = [], ["/usr/lib/qml"]
    for _ in range(5):
        found = list_dirs(image, level) or {}
        level = []
        for d, items in found.items():
            if d != "/usr/lib/qml" and any(n == "qmldir" for n, _ in items):
                modules.append(d[len("/usr/lib/qml/"):].replace("/", "."))
            level += [f"{d}/{n}" for n, is_dir in items if is_dir and '"' not in n]
        if not level:
            break
    return {"libs": libs, "qml": sorted(modules)}

def needed_libs(binary):
    out = run(["readelf", "-d", binary])
    return None if out is None else sorted(set(re.findall(r"\(NEEDED\).*\[(.+?)\]", out)))


# ============================================================================ 場所
class Place:
    def __init__(self, repo, workdir):
        self.repo = os.path.abspath(os.path.expanduser(repo)) if repo else ""
        self.work = os.path.abspath(os.path.expanduser(workdir or "~/opencruise-yocto"))
        self.build = self.work + "/build"
        self.updates = self.work + "/updates"
        self.manager = self.work + "/manager"
        self.records = self.manager + "/records"
        self.conf = parse_conf(read(self.work + "/opencruise-os.conf"))
        self.script = self.repo + "/scripts/build-os.sh"

    @property
    def machine(self): return self.conf.get("MACHINE", "intel-corei7-64")
    @property
    def from_git(self): return self.conf.get("SRC_MODE", "local") == "git"
    @property
    def images(self): return f"{self.build}/tmp/deploy/images/{self.machine}"

    def need_repo(self):
        if not os.path.isfile(self.script):
            raise Problem(f"リポジトリが見つかりません: {self.repo or '(まだ選んでいません)'}(scripts/build-os.sh がある所を選んでください)")

    def newest(self, pattern_dir, regex):
        try:
            names = [n for n in os.listdir(pattern_dir) if re.match(regex, n)]
        except OSError:
            return None
        names.sort(key=lambda n: os.path.getmtime(os.path.join(pattern_dir, n)))
        return os.path.join(pattern_dir, names[-1]) if names else None

    def load_records(self):
        out = []
        try: names = os.listdir(self.records)
        except OSError: return out
        for n in names:
            if n.endswith(".json"):
                try: out.append(json.loads(read(f"{self.records}/{n}")))
                except ValueError: pass
        return sorted(out, key=lambda r: r["build"])

    def save_record(self, rec):
        write_json(f"{self.records}/{rec['kind']}-{rec['build']}.json", rec)

def app_repo(place):
    """アプリのソースを GitHub から取る設定のときに、その main を読む場所(リポジトリ, コミット)"""
    recipe = read(place.repo + "/yocto/meta-opencruise/recipes-opencruise/opencruise/opencruise_git.bb")
    url = (re.search(r'^OC_GIT_URL = "(.+?)"', recipe, re.M) or [None, ""])[1]
    branch = (re.search(r'^OC_GIT_BRANCH = "(.+?)"', recipe, re.M) or [None, "main"])[1]
    if not url:
        return None
    def same(u): return re.sub(r"^(https?://|git@|ssh://git@)|\.git$", "", (u or "").strip()).replace(":", "/").lower()
    repo = place.repo
    if same(git(repo, "remote", "get-url", "origin")) != same(url):
        repo = place.manager + "/app.git"
        if not os.path.isdir(repo):
            os.makedirs(place.manager, exist_ok=True)
            if run(["git", "clone", "--quiet", "--bare", url, repo], timeout=900) is None:
                return None
    if git(repo, "fetch", "--quiet", url, f"+refs/heads/{branch}:refs/opencruise/{branch}", timeout=180) is None \
            and git(repo, "rev-parse", "--verify", "--quiet", f"refs/opencruise/{branch}") is None:
        return None
    return repo, (git(repo, "rev-parse", f"refs/opencruise/{branch}") or "").strip()

def source_now(place):
    """今ビルドしたら入るソース。(Tree, 説明)"""
    place.need_repo()
    tree = local_tree(place.repo, place.manager + "/hash-cache.json")
    if not place.from_git:
        head = (git(place.repo, "log", "-1", "--format=%h %s") or "").strip()
        # Windows 側のフォルダは、WSL の git から見ると改行の違いで全部が変更に見え、時間もかかるので確かめない
        dirty = None if place.repo.startswith("/mnt/") else bool((git(place.repo, "status", "--porcelain", timeout=60) or "").strip())
        return tree, {"from": "folder", "commit": head, "dirty": dirty}
    found = app_repo(place)
    remote = commit_tree(*found) if found else None
    if remote is None:
        raise Problem("GitHub の main を読めませんでした(ネットワークか、リポジトリの権限を確かめてください)")
    # アプリのレシピが読む所だけ GitHub の main、OS の構成(yocto/)は手元
    files = {p: n for p, n in tree.files.items() if not p.startswith(APP_PARTS)}
    files.update({p: n for p, n in remote.files.items() if p.startswith(APP_PARTS)})
    head = (git(found[0], "log", "-1", "--format=%h %s", found[1]) or "").strip()
    return Tree(files, lambda p: (remote if p.startswith(APP_PARTS) else tree).read(p)), {"from": "github", "commit": head, "dirty": False}

def slot_mb(tree):
    m = re.search(r'^OPENCRUISE_SLOT_MB\s*\??=\s*"(\d+)"', tree.read("yocto/meta-opencruise/conf/distro/opencruise-os.conf"), re.M)
    return m[1] if m else ""

def fingerprint(place, tree):
    """ファイル以外で、OS の中身を決めるもの"""
    lock = [l.strip() for l in read(place.work + "/layers.lock").splitlines() if l.strip() and not l.startswith("#")]
    ca = place.work + "/rauc-keys/opencruise-ca.cert.pem"
    appkey = place.work + "/app-keys/app-update.pub.pem"
    local = read(place.build + "/conf/local.conf")
    return {"appkey": sha256(appkey)[:16] if os.path.isfile(appkey) else "",
            "conf": {k: place.conf.get(k, "") for k in CONF_NAMES}, "layers": sorted(lock),
            "ca": sha256(ca)[:16] if os.path.isfile(ca) else "", "slot": slot_mb(tree),
            "local": hashlib.sha256(local.encode()).hexdigest()[:16] if local else "", "wants": wanted_parts(tree)}


# ============================================================================ 記録
def adopt_old(place, records):
    """この仕組みより前に作った OS を、更新ファイルのメモに残っているコミットから記録にする(分からない所は「不明」)"""
    have = {r["build"] for r in records if r["kind"] == "os"}
    found = {}
    try: names = os.listdir(place.updates)
    except OSError: names = []
    for n in names:
        m = re.match(r"^opencruise-os-(\d{14})\.raucb$", n)
        if m and m[1] not in have:
            note = {}
            try: note = json.loads(read(f"{place.updates}/opencruise-os-{m[1]}.json") or "{}")
            except ValueError: pass
            c = re.search(r"アプリ ([0-9a-f]{7,40})", note.get("notes", ""))
            found[m[1]] = c[1] if c else ""
    try: names = os.listdir(place.work + "/installer")
    except OSError: names = []
    for n in names:
        m = re.match(r"^opencruise-os-installer-(\d{14})$", n)
        if m and m[1] not in have:
            found.setdefault(m[1], "")
    for build, commit in found.items():
        tree = commit_tree(place.repo, commit) if commit else None
        rec = {"kind": "os", "build": build, "old": True, "commit": commit, "delivered": [],
               "tree": tree.files if tree else None, "contents": current_contents(place, build)}
        if tree:
            rec["print"] = {"slot": slot_mb(tree), "wants": wanted_parts(tree)}
        place.save_record(rec)
        records.append(rec)
    records.sort(key=lambda r: r["build"])
    return records

def current_contents(place, build):
    """今できているイメージがその OS なら、中のライブラリの一覧"""
    target = place.conf.get("TARGET", "opencruise-image")
    idf = place.newest(place.images, rf"^{re.escape(target)}-{re.escape(place.machine)}.*\.os-build-id$")
    if not idf or read(idf).strip() != build:
        return None
    return os_contents(place.newest(place.images, rf"^{re.escape(target)}-{re.escape(place.machine)}.*\.ext4$"))

def base_os(records, chosen=None):
    """車に入っているとみなす OS: 画面で選んだもの → 最後に配ったもの → 最後に作ったもの"""
    oses = [r for r in records if r["kind"] == "os"]
    for r in oses:
        if r["build"] == chosen:
            return r
    given = [r for r in oses if r.get("delivered")]
    if given:
        return max(given, key=lambda r: (max(d["time"] for d in r["delivered"]), r["build"]))
    return oses[-1] if oses else None


# ============================================================================ 判断
def decide(base, tree, now, lacked=None):
    """基準の OS の記録と今を比べて、更新の種類と理由を返す。lacked は、前のアプリのビルドで分かった、その OS に無いライブラリ"""
    if base is None:
        return {"kind": "os", "first": True, "reasons": ["前に作った OS の記録がありません。はじめの 1 回は OS から作ります"], "notes": [], "count": 0}
    if base.get("tree") is None:
        return {"kind": "os", "reasons": [f"車の OS({base['build']})を、どのソースから作ったか分かりません。OS の更新なら確実です"], "notes": [], "count": 0}
    groups = {}
    diff = changed(base["tree"], tree.files, base.get("repo"))
    for p in diff:
        kind, name = classify(p)
        groups.setdefault(kind, {}).setdefault(name, []).append(p)
    def lines(kind):
        out = []
        for name, files in sorted(groups.get(kind, {}).items(), key=lambda g: -len(g[1])):
            shown = "、".join(os.path.basename(f) for f in files[:3])
            out.append(f"{name}: {len(files)} 個のファイル({shown}{' など' if len(files) > 3 else ''})")
        return out
    old = base.get("print") or {}
    # ---- 入れ直し
    re_reasons = lines("reinstall")
    if old.get("slot") and now["slot"] and old["slot"] != now["slot"]:
        re_reasons.append(f"OS の面の大きさ: {old['slot']} MB → {now['slot']} MB")
    if old.get("ca") and old["ca"] != now["ca"]:
        re_reasons.append("OS の更新に署名する鍵が、車に入っているものと違います")
    # ---- OS
    os_reasons = lines("os")
    for k, name in CONF_NAMES.items():
        a, b = (old.get("conf") or {}).get(k), now["conf"].get(k)
        if a is not None and a != b:
            (re_reasons if k in REINSTALL_CONF else os_reasons).append(f"{name}: {a or '(なし)'} → {b or '(なし)'}")
    if "layers" in old and old["layers"] != now["layers"]:
        names = {l.split()[0] for l in set(old["layers"]) ^ set(now["layers"])}
        os_reasons.append("Yocto の部品の版が変わりました(" + "、".join(sorted(names)) + ")")
    if old.get("appkey") and old["appkey"] != now["appkey"]:
        os_reasons.append("アプリの更新に署名する鍵が変わりました(新しい鍵は、OS の更新で車に入ります)")
    if "local" in old and old["local"] != now["local"]:
        os_reasons.append("自分で書いた設定(local.conf)が変わりました")
    contents = base.get("contents")
    missing = []
    for w in sorted(set(now["wants"]) - set(old.get("wants") or now["wants"])):
        kind, _, name = w.partition(":")
        name = name.lstrip(":")
        if contents and kind == "qml" and name in contents["qml"]: continue
        if contents and kind == "Qt6" and f"libQt6{name}.so.6" in contents["libs"]: continue
        missing.append(name)
    if missing:
        os_reasons.append("車の OS に無いかもしれない部品を使うようになりました(" + "、".join(missing[:6]) + ")")
    if lacked:
        os_reasons.append("前にビルドしたアプリが、車の OS に無いライブラリを使っていました(" + "、".join(lacked[:4]) + ")")
    notes = []
    if groups.get("grub"):
        notes.append("起動メニュー(GRUB)の変更は、OS の更新では入りません。反映するには、インストーラーの USB で入れ直します")
    if groups.get("installer"):
        notes.append("インストーラーの変更は、次に作るインストーラーの USB に入ります(車の更新には関係しません)")
    if base.get("old"):
        notes.append("車の OS は、この仕組みより前に作ったものです。そのときの答え・部品の版・コミットしていない変更は分からないので、比べていません")
    if contents is None:
        notes.append("車の OS の中のライブラリの一覧がないので、アプリのビルド後の確認はできません")
    app_reasons = lines("app")
    if re_reasons:   kind, reasons = "reinstall", re_reasons + os_reasons
    elif os_reasons: kind, reasons = "os", os_reasons
    elif app_reasons: kind, reasons = "app", app_reasons
    else:            kind, reasons = "none", ["車の OS を作ったときから、変わったものはありません"]
    return {"kind": kind, "reasons": reasons, "also": app_reasons if kind in ("os", "reinstall") else [], "notes": notes, "count": len(diff)}

def judge(place, chosen=None, pull=False):
    place.need_repo()
    pulled = None
    if pull:
        pulled = pull_latest(place)
    tree, source = source_now(place)
    records = adopt_old(place, place.load_records())
    now = fingerprint(place, tree)
    base = base_os(records, chosen)
    if base and base.get("old"):
        base = {**base, "repo": place.repo}
    try: lacked = json.loads(read(place.manager + "/needs-os.json") or "{}")
    except ValueError: lacked = {}
    verdict = decide(base, tree, now, lacked.get("lacks") if base and lacked.get("base") == base["build"] else None)
    if base and not base.get("delivered") and verdict["kind"] in ("app", "none"):
        verdict["notes"].insert(0, "まだ配っていない OS と比べています。車の OS がこれより前のものなら、下の「車に入っている OS」で選び直してください")
    # 最後に作ったもの(アプリでも OS でも)から変わっていなければ、もう作ってある
    last = records[-1] if records else None
    same = bool(last and last.get("tree") == tree.files and (last.get("print") or {}) == now)
    verdict["already"] = {"kind": last["kind"], "build": last["build"]} if same and (last["kind"] == verdict["kind"] or last["kind"] == "os") else None
    verdict["base"] = {"build": base["build"], "delivered": bool(base.get("delivered"))} if base else None
    verdict["oses"] = [{"build": r["build"], "delivered": [d["how"] for d in r.get("delivered", [])]} for r in reversed(records) if r["kind"] == "os"]
    verdict["source"] = source
    verdict["pulled"] = pulled
    return verdict, tree, now, records, base

def pull_latest(place):
    """GitHub の最新を取り込む(早送りできて、手元に変更がないときだけ。自分で作業しているフォルダを壊さない)"""
    if git(place.repo, "rev-parse", "--abbrev-ref", "@{u}") is None:
        return "送り先の決まっていないブランチなので、取り込みませんでした"
    if git(place.repo, "fetch", "--quiet", timeout=120) is None:
        return "GitHub に届かなかったので、今あるソースのまま比べました"
    behind = (git(place.repo, "rev-list", "--count", "HEAD..@{u}") or "0").strip()
    if behind == "0":
        return "GitHub の最新と同じです"
    if (git(place.repo, "status", "--porcelain", "--untracked-files=no", timeout=120) or "").strip():
        return f"GitHub に新しい変更が {behind} 件ありますが、WSL のフォルダにコミットしていない変更があるので、取り込みませんでした"
    if git(place.repo, "merge", "--ff-only", "--quiet", "@{u}", timeout=300) is None:
        return f"GitHub に新しい変更が {behind} 件ありますが、手元のコミットと枝分かれしているので、取り込みませんでした"
    return f"GitHub の新しい変更を {behind} 件取り込みました"


# ============================================================================ 状態
def host_packages(place):
    m = re.search(r'^HOST_PKGS="(.+?)"', read(place.script), re.M)
    return m[1].split() if m else []

def missing_packages(place):
    if not shutil.which("dpkg-query"):
        return []
    out = run(["dpkg-query", "-W", "-f=${binary:Package} ${db:Status-Status}\n"]) or ""
    have = {l.split()[0].split(":")[0] for l in out.splitlines() if l.endswith(" installed")}
    return [p for p in host_packages(place) + ["openssl"] if not any(a in have for a in p.split("|"))]

def has_locale():
    return bool(re.search(r"^en_US\.utf-?8$", run(["locale", "-a"]) or "", re.I | re.M))

def userns_ok():
    return run(["unshare", "--user", "--map-root-user", "--net", "true"]) is not None or os.path.isfile("/etc/apparmor.d/opencruise-bitbake")

def free_gb(path):
    while not os.path.isdir(path):
        path = os.path.dirname(path)
    return shutil.disk_usage(path).free // (1 << 30)

def info(place):
    repo_ok = os.path.isfile(place.script)
    todo = []
    if repo_ok:
        miss = missing_packages(place)
        if miss: todo.append("ビルドに要るパッケージを入れる(" + "、".join(p.split("|")[0] for p in miss[:5]) + (" など" if len(miss) > 5 else "") + ")")
        if not has_locale(): todo.append("ロケール en_US.UTF-8 を作る")
        if not userns_ok(): todo.append("BitBake にユーザー名前空間を許可する")
    memory = 0
    m = re.search(r"MemTotal:\s+(\d+)", read("/proc/meminfo"))
    if m: memory = round(int(m[1]) / 1048576)
    return {"repo": place.repo, "repoOk": repo_ok, "onWindows": place.repo.startswith("/mnt/"), "workdir": place.work, "workdirExists": os.path.isdir(place.build),
            "todo": todo, "free": free_gb(place.work), "memory": memory, "cpus": os.cpu_count(),
            "licenseOk": place.conf.get("FFMPEG_OK") == "yes", "configured": os.path.isfile(place.build + "/conf/auto.conf"),
            "fromGit": place.from_git, "machine": place.machine, "devMode": place.conf.get("DEV_MODE", "yes") == "yes",
            "keys": os.path.isfile(place.work + "/rauc-keys/signing.key.pem"), "running": running_pid(place) is not None, "user": pwd.getpwuid(os.getuid()).pw_name}

def find():
    """リポジトリと作業フォルダの候補。前にビルドしたときの設定に書いてある場所を先に"""
    home = os.path.expanduser("~")
    works, repos = [], []
    for base in [home] + ([d for d in ("/opt", "/srv", "/mnt/wsl") if os.path.isdir(d)]):
        for cur, dirs, _ in os.walk(base):
            depth = cur[len(base):].count("/")
            if os.path.isfile(cur + "/opencruise-os.conf"): works.append(cur); dirs[:] = []; continue
            if os.path.isfile(cur + "/scripts/build-os.sh") and os.path.isdir(cur + "/yocto/meta-opencruise"): repos.append(cur); dirs[:] = []; continue
            dirs[:] = [d for d in dirs if not d.startswith(".") and d not in SKIP_DIRS] if depth < 3 else []
    for w in works:
        m = re.search(r"^\s*(/\S+)/yocto/meta-opencruise", read(w + "/build/conf/bblayers.conf"), re.M)
        if m and os.path.isdir(m[1]):
            repos = [m[1]] + [r for r in repos if r != m[1]]
    works.sort(key=lambda w: -os.path.getmtime(w + "/opencruise-os.conf"))
    return {"repos": repos, "workdirs": works or [home + "/opencruise-yocto"], "home": home}

def prepare(place):
    """root で: 足りないパッケージ・ロケール・AppArmor の許可(build-os.sh の fix_host と同じもの)"""
    if os.getuid() != 0:
        raise Problem("root で実行してください")
    place.need_repo()
    env = {**os.environ, "DEBIAN_FRONTEND": "noninteractive"}
    def sh(cmd, must=True):
        r = subprocess.run(cmd, env=env, stdin=subprocess.DEVNULL, stderr=subprocess.STDOUT)
        if must and r.returncode: raise Problem(f"{' '.join(cmd[:3])} が失敗しました(上のログを見てください)")
    miss = missing_packages(place)
    if miss:
        emit(stage="prepare", text="パッケージを入れています")
        sh(["apt-get", "update", "-o", "DPkg::Lock::Timeout=120"], must=False)
        pick = []
        for p in miss:
            for a in p.split("|"):
                m = re.search(r"Candidate: (\S+)", run(["apt-cache", "policy", a]) or "")
                if m and m[1] != "(none)": pick.append(a); break
            else:
                raise Problem(f"この Linux には {p} がありません(Ubuntu 22.04 以降を使ってください)")
        sh(["apt-get", "install", "-y", "-o", "DPkg::Lock::Timeout=120", *pick])
    if not has_locale():
        emit(stage="prepare", text="ロケールを作っています")
        text = re.sub(r"^# *(en_US\.UTF-8 UTF-8)", r"\1", read("/etc/locale.gen"), flags=re.M)
        if not re.search(r"^en_US\.UTF-8 UTF-8", text, re.M): text += "\nen_US.UTF-8 UTF-8\n"
        with open("/etc/locale.gen", "w", encoding="utf-8") as f: f.write(text)
        sh(["locale-gen"])
    if not userns_ok() and os.path.isdir("/etc/apparmor.d"):
        emit(stage="prepare", text="BitBake の許可を足しています")
        with open("/etc/apparmor.d/opencruise-bitbake", "w", encoding="utf-8") as f:
            f.write(f"abi <abi/4.0>,\ninclude <tunables/global>\nprofile opencruise-bitbake {place.work}/sources/bitbake/bin/bitbake flags=(unconfined) {{\n"
                    "  userns,\n  include if exists <local/opencruise-bitbake>\n}\n")
        sh(["apparmor_parser", "-r", "/etc/apparmor.d/opencruise-bitbake"])
    return {"ok": True}


# ============================================================================ ビルド
def pid_file(place): return place.manager + "/build.pid"

def running_pid(place):
    try: pid, start = read(pid_file(place)).split()
    except ValueError: return None
    stat = read(f"/proc/{pid}/stat")
    return int(pid) if stat and stat.rsplit(")", 1)[1].split()[19] == start else None     # 番号の使い回しを、起動時刻で見分ける

def cancel(place):
    pid = running_pid(place)
    if pid is None:
        return {"stopped": False}
    for sig, wait in ((signal.SIGINT, 45), (signal.SIGINT, 30), (signal.SIGTERM, 15), (signal.SIGKILL, 5)):
        # 1 回目の INT で bitbake は動いている作業を終えてから止まり、2 回目ですぐ止める。続きは次のビルドで再開できる
        try: os.killpg(pid, sig)
        except ProcessLookupError: break
        for _ in range(wait * 2):
            if running_pid(place) is None: return {"stopped": True}
            time.sleep(0.5)
    return {"stopped": running_pid(place) is None}

STOPPING = False
def on_stop(*_):
    """止める合図。自分はすぐ終わらず、bitbake が片付け終わるのを待つ"""
    global STOPPING
    STOPPING = True

def build_os(place, args, stage, text):
    """build-os.sh を質問なしで動かし、bitbake の進み具合を読む"""
    if STOPPING: raise Problem("止めました")
    emit(stage=stage, text=text, done=0, total=0)
    cmd = ["bash", place.script, "--workdir", place.work, "--yes", "--no-tui", "--accept-licenses", *args]
    env = {**os.environ, "OPENCRUISE_NO_PUBLISH": "1", "LC_ALL": "C.UTF-8", "TERM": "dumb"}
    p = subprocess.Popen(cmd, cwd=place.repo, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    shown, bad = 0.0, []
    for raw in p.stdout:
        line = raw.decode("utf-8", "replace").rstrip()
        m = re.search(r"Running (?:noexec )?task (\d+) of (\d+)", line) or re.search(r"Running setscene task (\d+) of (\d+)", line)
        if m:
            if time.time() - shown > 0.5 or m[1] == m[2]:
                shown = time.time()
                what = re.search(r"/([^/]+?)(?:_[^/]*)?\.bb:do_(\w+)", line)
                emit(stage=stage, text=text, done=int(m[1]), total=int(m[2]), now=f"{what[1]} {what[2]}" if what else "")
        if line.lstrip().startswith("✖"): bad.append(line.strip()[1:].strip())
        if line.startswith("エラー:"): bad.append(line[4:].strip())
        say(line)
    code = p.wait()
    if STOPPING: raise Problem("止めました(続きは、次のビルドで再開します)")
    if code:
        raise Problem(bad[0] if bad else f"{text} に失敗しました(ログを見てください)")

def build(place, kind, chosen=None, installer=True):
    place.need_repo()
    if running_pid(place) is not None:
        raise Problem("ビルドはもう動いています")
    os.makedirs(place.manager, exist_ok=True)
    try: os.setsid()
    except OSError: pass
    signal.signal(signal.SIGINT, on_stop)
    signal.signal(signal.SIGTERM, on_stop)
    with open(pid_file(place), "w") as f:
        f.write(f"{os.getpid()} {read('/proc/self/stat').rsplit(')', 1)[1].split()[19]}")
    try:
        return _build(place, kind, chosen, installer)
    finally:
        try: os.remove(pid_file(place))
        except OSError: pass

def _build(place, kind, chosen, installer):
    emit(stage="judge", text="ソースを確かめています")
    if kind == "os" or not os.path.isfile(place.build + "/conf/auto.conf"):
        build_os(place, ["--config-only"], "config", "部品の取得と設定")
        place = Place(place.repo, place.work)        # 答えができた・変わったかもしれない
    verdict, tree, now, records, base = judge(place, chosen)   # ビルドする直前の中身を記録する
    source = verdict["source"]
    if kind == "app":
        build_os(place, ["--app-update"], "build", "アプリのビルド")
        made = place.newest(place.updates, r"^opencruise-app-\d{14}\.ocapp$")
        if not made: raise Problem("アプリの更新ファイルが見つかりません")
        number = re.search(r"(\d{14})", os.path.basename(made))[1]
        emit(stage="check", text="車の OS で動くか確かめています")
        lacks = check_app(made, base)
        memo = place.manager + "/needs-os.json"
        if lacks:
            write_json(memo, {"base": base["build"], "lacks": lacks})
            held = place.manager + "/held"           # 車に入れてしまわないように、よけておく
            os.makedirs(held, exist_ok=True)
            os.replace(made, f"{held}/{os.path.basename(made)}")
            run(["bash", place.repo + "/scripts/update-server.sh", "--index-only", place.updates])
            return {"kind": "app", "needOs": True, "lacks": lacks, "base": base["build"]}
        if os.path.isfile(memo): os.remove(memo)
        rec = {"kind": "app", "build": number, "tree": tree.files, "print": now, "base": base["build"] if base else None, "delivered": []}
        files = [made]
    else:
        build_os(place, ["--os-update"], "build", "OS のビルド")
        made = place.newest(place.updates, r"^opencruise-os-\d{14}\.raucb$")
        if not made: raise Problem("OS の更新ファイルが見つかりません")
        number = re.search(r"(\d{14})", os.path.basename(made))[1]
        files = [made]
        emit(stage="check", text="OS の中身を記録しています")
        rec = {"kind": "os", "build": number, "tree": tree.files, "print": now,
               "contents": current_contents(place, number), "delivered": []}
        if installer:
            build_os(place, ["--installer"], "installer", "インストーラーの作成")
            folder = f"{place.work}/installer/opencruise-os-installer-{number}"
            if os.path.isdir(folder): files.append(folder)
    rec.update(created=time.strftime("%Y-%m-%dT%H:%M:%S%z"), commit=source["commit"])
    place.save_record(rec)
    notes = ""
    if kind == "app":
        try:
            with tarfile.open(files[0]) as t: notes = json.load(t.extractfile("manifest.json")).get("notes", "")
        except (OSError, KeyError, ValueError, tarfile.TarError): pass
    else:
        try: notes = json.loads(read(files[0][:-6] + ".json") or "{}").get("notes", "")
        except ValueError: pass
    return {"kind": kind, "build": number, "notes": notes, "base": rec.get("base"),
            "files": [{"path": f, "folder": os.path.isdir(f), "size": size_of(f), "sha256": "" if os.path.isdir(f) else sha256(f)} for f in files]}

def size_of(path):
    if os.path.isfile(path): return os.path.getsize(path)
    return sum(os.path.getsize(os.path.join(b, n)) for b, _, names in os.walk(path) for n in names)

def check_app(ocapp, base):
    """アプリが使うライブラリのうち、車の OS に無いもの"""
    contents = (base or {}).get("contents")
    if not contents: return []
    with tempfile.TemporaryDirectory() as tmp:
        try:
            with tarfile.open(ocapp) as outer, tarfile.open(fileobj=outer.extractfile("payload.tar.gz"), mode="r:gz") as inner:
                with open(tmp + "/opencruise", "wb") as f: shutil.copyfileobj(inner.extractfile("usr/bin/opencruise"), f)
        except (OSError, KeyError, tarfile.TarError) as e:
            raise Problem(f"できた更新ファイルを読めません: {e}")
        need = needed_libs(tmp + "/opencruise")
    if need is None: say("  ・readelf がないので、ライブラリの確認を飛ばしました"); return []
    have = set(contents["libs"])
    return [n for n in need if n not in have]

def mark(place, kind, number, how):
    path = f"{place.records}/{kind}-{number}.json"
    if not os.path.isfile(path):
        return {"ok": False}
    rec = json.loads(read(path))
    rec["delivered"] = [d for d in rec.get("delivered", []) if d["how"] != how] + [{"how": how, "time": time.time()}]
    place.save_record(rec)
    return {"ok": True}


# ============================================================================ 本体
def main():
    for s in (sys.stdout, sys.stderr): s.reconfigure(encoding="utf-8", errors="replace")
    if len(sys.argv) == 3 and sys.argv[1] == "--json":     # 管理画面から(引数の書き方の違いを避けるため、まとめて渡す)
        a = json.loads(base64.b64decode(sys.argv[2]))
    else:
        p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
        p.add_argument("do", choices=["find", "info", "judge", "build", "mark", "cancel", "prepare"])
        p.add_argument("args", nargs="*")
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) if "__file__" in globals() else ""
        p.add_argument("--repo", default=here)
        p.add_argument("--workdir", default="~/opencruise-yocto")
        n = p.parse_args()
        a = {"do": n.do, "repo": n.repo, "workdir": n.workdir}
        if n.do == "build": a["kind"] = n.args[0] if n.args else p.error("build app か build os")
        if n.do == "mark": a["kind"], a["build"], a["how"] = n.args if len(n.args) == 3 else p.error("mark <app|os> <ビルド番号> <配り方>")
    place = Place(a.get("repo", ""), a.get("workdir", ""))
    try:
        do = a["do"]
        if do == "find": result = find()
        elif do == "info": result = info(place)
        elif do == "judge": result = judge(place, a.get("base"), a.get("pull", False))[0]
        elif do == "build":
            if a["kind"] not in ("app", "os"): raise Problem("種類は app か os です")
            result = build(place, a["kind"], a.get("base"), a.get("installer", True))
        elif do == "mark": result = mark(place, a["kind"], a["build"], a["how"])
        elif do == "cancel": result = cancel(place)
        elif do == "prepare": result = prepare(place)
        emit(result=result)
    except Problem as e:
        emit(error=str(e))
        return 1
    except KeyboardInterrupt:
        emit(error="止めました")
        return 130
    return 0

if __name__ == "__main__":
    sys.exit(main())
