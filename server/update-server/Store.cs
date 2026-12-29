using System.Security.Cryptography;
using System.Text.Json;

namespace OpenCruise.UpdateServer;

public sealed class Release
{
    public string Kind { get; set; } = "";        // "app" / "os"
    public string Build { get; set; } = "";       // YYYYMMDDhhmmss
    public string Version { get; set; } = "";
    public string File { get; set; } = "";
    public long Size { get; set; }
    public string Sha256 { get; set; } = "";
    public string Notes { get; set; } = "";
    public string Source { get; set; } = "";      // どのコミットのビルドか
    public string Signature { get; set; } = "";   // Packages.CheckSignature の値。OS は "device"(車が確かめる)
    public string Via { get; set; } = "";         // 入れ方("送信" / "管理画面" / "フォルダ")
    public DateTimeOffset Added { get; set; }
}

public sealed class Car
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string KeyHash { get; set; } = "";     // 合言葉そのものは残さない
    public bool Enabled { get; set; } = true;
    public DateTimeOffset Created { get; set; }
    public DateTimeOffset? LastSeen { get; set; } // 外から最後に使われた時刻
}

public sealed class LogLine
{
    public DateTimeOffset At { get; set; }
    public string Text { get; set; } = "";
}

public sealed class StoreData
{
    public List<Release> Releases { get; set; } = [];
    public string PublishedApp { get; set; } = "";
    public string PublishedOs { get; set; } = "";
    public List<Car> Cars { get; set; } = [];
    public string AdminPassword { get; set; } = "";     // PBKDF2
    public string UploadTokenHash { get; set; } = "";
    public string AppPublicKey { get; set; } = "";      // アプリの更新ファイルの署名を確かめる鍵(PEM。公開の方)
    public List<LogLine> Log { get; set; } = [];
}

/// <summary>更新ファイルの置き場所(files/)と、版・公開・車の登録(state.json)。</summary>
public sealed class Store
{
    private readonly Lock _gate = new();
    private readonly string _stateFile;
    private readonly ILogger<Store> _log;
    private readonly SemaphoreSlim _import = new(1, 1);
    private StoreData _data;

    public string Root { get; }
    public string Files { get; }
    public string Partial { get; }
    public string Inbox { get; }

    public Store(string root, ILogger<Store> log)
    {
        _log = log;
        Root = root;
        Files = Directory.CreateDirectory(Path.Combine(root, "files")).FullName;
        Partial = Directory.CreateDirectory(Path.Combine(root, "partial")).FullName;
        Inbox = Directory.CreateDirectory(Path.Combine(root, "inbox")).FullName;
        _stateFile = Path.Combine(root, "state.json");
        _data = File.Exists(_stateFile) ? JsonSerializer.Deserialize<StoreData>(File.ReadAllText(_stateFile), Settings.Json) ?? new StoreData() : new StoreData();
        // 手で消されたファイルは一覧から外す
        var missing = _data.Releases.RemoveAll(r => !File.Exists(PathOf(r)));
        if (missing > 0) { _log.LogWarning("{Count} release file(s) are missing and were dropped from the list", missing); FixPublished(); Save(); }
    }

    public string PathOf(Release r) => Path.Combine(Files, r.File);

    public T Read<T>(Func<StoreData, T> read) { lock (_gate) return read(_data); }

    public T Change<T>(Func<StoreData, T> change)
    {
        lock (_gate)
        {
            var result = change(_data);
            Save();
            return result;
        }
    }

    private void Save() => AtomicFile.Write(_stateFile, JsonSerializer.Serialize(_data, Settings.Json));

    private void FixPublished()
    {
        if (!_data.Releases.Any(r => r.Kind == "app" && r.Build == _data.PublishedApp)) _data.PublishedApp = "";
        if (!_data.Releases.Any(r => r.Kind == "os" && r.Build == _data.PublishedOs)) _data.PublishedOs = "";
    }

    /// <summary>管理画面の「記録」に 1 行足す(新しい 200 行まで)。</summary>
    public void Note(string text)
    {
        _log.LogInformation("activity: {Text}", text);
        lock (_gate)
        {
            _data.Log.Insert(0, new LogLine { At = DateTimeOffset.Now, Text = text });
            if (_data.Log.Count > 200) _data.Log.RemoveRange(200, _data.Log.Count - 200);
            Save();
        }
    }

    // ---------------------------------------------------------------- 公開
    public Release? Published(string kind)
    {
        lock (_gate)
        {
            var build = kind == "app" ? _data.PublishedApp : _data.PublishedOs;
            return build == "" ? null : _data.Releases.Find(r => r.Kind == kind && r.Build == build);
        }
    }

    public Release? PublishedFile(string file) =>
        new[] { Published("app"), Published("os") }.FirstOrDefault(r => r is not null && r.File == file);

    /// <summary>build が空なら公開をやめる。</summary>
    public void Publish(string kind, string build)
    {
        lock (_gate)
        {
            var release = _data.Releases.Find(r => r.Kind == kind && r.Build == build);
            if (build != "" && release is null) throw new PackageException("その版はありません");
            if (release?.Signature == "invalid") throw new PackageException("署名が合わない版は公開できません(車も受け付けません)");
            if (kind == "app") _data.PublishedApp = build; else _data.PublishedOs = build;
            Save();
        }
        Note(build == "" ? $"{KindName(kind)}の公開をやめました" : $"{KindName(kind)} {build} を公開しました");
    }

    public void Delete(string kind, string build)
    {
        lock (_gate)
        {
            var release = _data.Releases.Find(r => r.Kind == kind && r.Build == build) ?? throw new PackageException("その版はありません");
            if (Published(kind)?.Build == build) throw new PackageException("公開中の版は消せません。先に別の版を公開するか、公開をやめてください");
            try
            {
                File.Delete(PathOf(release));
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                throw new PackageException("ファイルを消せません(車がダウンロード中かもしれません)。少し待ってからもう一度試してください");
            }
            _data.Releases.Remove(release);
            Save();
        }
        Note($"{KindName(kind)} {build} を消しました");
    }

    public static string KindName(string kind) => kind == "app" ? "アプリ" : "OS";

    // ---------------------------------------------------------------- 取り込み
    /// <summary>
    /// temp のファイルを確かめて一覧に入れる(成功したら temp は files/ へ移る)。expectedSha が空でなければ、全体の sha256 も比べる。
    /// </summary>
    public async Task<(Release Release, bool Already)> ImportAsync(string temp, string name, string notes, string expectedSha, string via, CancellationToken stop)
    {
        await _import.WaitAsync(stop);
        try
        {
            string sha;
            await using (var stream = new FileStream(temp, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, useAsync: true))
                sha = Convert.ToHexStringLower(await SHA256.HashDataAsync(stream, stop));
            if (expectedSha != "" && !string.Equals(sha, expectedSha, StringComparison.OrdinalIgnoreCase))
                throw new PackageException("送られたファイルが壊れています(sha256 が合いません)");
            var info = await Packages.ReadAsync(temp, name, notes, Read(d => d.AppPublicKey), stop);
            if (info.Signature == "invalid") throw new PackageException("署名が合いません(別の鍵で作られたか、書き換えられています)");

            var existing = Read(d => d.Releases.Find(r => r.Kind == info.Kind && r.Build == info.Build));
            if (existing is not null)
            {
                if (existing.Sha256 != sha) throw new PackageException($"同じビルド番号({info.Build})で中身の違うファイルが、もう入っています");
                File.Delete(temp);
                return (existing, true);
            }
            var release = new Release
            {
                Kind = info.Kind, Build = info.Build, Version = info.Version, File = info.FileName, Size = new FileInfo(temp).Length,
                Sha256 = sha, Notes = info.Notes, Source = info.Source, Signature = info.Signature, Via = via, Added = DateTimeOffset.Now,
            };
            File.Move(temp, PathOf(release), overwrite: true);
            Change(d => { d.Releases.Add(release); return 0; });
            Note($"{KindName(release.Kind)} {release.Build} が入りました({via})");
            return (release, false);
        }
        finally
        {
            _import.Release();
        }
    }

    /// <summary>署名の鍵を登録し、入っているアプリの版の署名を確かめ直す。</summary>
    public async Task SetPublicKeyAsync(string pem, CancellationToken stop)
    {
        if (pem != "" && !Packages.ValidPublicKey(pem)) throw new PackageException("署名を確かめる鍵(app-update.pub.pem)ではありません");
        Change(d => { d.AppPublicKey = pem; return 0; });
        foreach (var release in Read(d => d.Releases.Where(r => r.Kind == "app").ToList()))
        {
            var info = await Packages.ReadAsync(PathOf(release), release.File, "", pem, stop);
            Change(d => { release.Signature = info.Signature; return 0; });
        }
        if (Published("app")?.Signature == "invalid") Publish("app", "");   // 新しい鍵と合わない版は、車も受け付けない
        Note(pem == "" ? "署名の鍵を外しました" : "署名の鍵を登録しました");
    }
}
