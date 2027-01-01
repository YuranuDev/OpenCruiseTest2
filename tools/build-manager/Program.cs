// OpenCruise のビルド管理(Windows)。ダブルクリックで WSL を起こし、専用の窓に管理画面を出す。
//   ビルド(WSL の仮想ディスクの中)→ 保存(Windows のディスク)→ USB を作る / 更新サーバーで公開する、を 1 つの画面で行う。
//   アプリの更新で足りるか OS の更新が要るかは、scripts/build-manager.py が前に配った OS と比べて決める(基準もそこ)。
//
// 画面はこのパソコンの中(127.0.0.1)だけで開く。窓を閉じても、ビルドの途中なら終わるまで裏で続ける(もう一度開くと続きが見える)。
using System.Diagnostics;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using OpenCruise.BuildManager;

var addressFile = Path.Combine(AppSettings.Folder, "address.txt");
using var single = new Mutex(true, @"Local\OpenCruiseBuild", out var first);
if (!first)
{
    // もう動いている: その画面をもう一度開くだけ
    try { Window.Open(File.ReadAllText(addressFile)); } catch (IOException) { }
    return;
}

try { await RunAsync(); }
catch (Exception e) when (OperatingSystem.IsWindows()) { Window.Message("始められませんでした。\n\n" + e.Message); }

async Task RunAsync()
{
    var settings = AppSettings.Load();
    var jobs = new Jobs();
    var key = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(24));
    var seen = DateTimeOffset.Now;

    var builder = WebApplication.CreateBuilder(new WebApplicationOptions { ContentRootPath = AppContext.BaseDirectory, Args = [] });
    builder.Logging.ClearProviders();
    builder.WebHost.ConfigureKestrel(k => { k.Listen(IPAddress.Loopback, int.TryParse(Environment.GetEnvironmentVariable("OPENCRUISE_BUILD_PORT"), out var p) ? p : 0); k.AddServerHeader = false; });
    var app = builder.Build();

    // ほかの人・ほかのサイトのページからは使えないように: 起動のたびに変わる鍵(Cookie)と、ほかのサイトからは付けられない印を確かめる
    app.Use(async (context, next) =>
    {
        var request = context.Request;
        context.Response.Headers.CacheControl = "no-store";
        context.Response.Headers.XContentTypeOptions = "nosniff";
        if (request.Host.Host != "127.0.0.1") { context.Response.StatusCode = 403; return; }
        if (request.Path == "/" && request.Query["k"] == key)
        {
            context.Response.Cookies.Append("oc_build", key, new CookieOptions { HttpOnly = true, SameSite = SameSiteMode.Strict, Path = "/" });
            context.Response.Redirect("/");
            return;
        }
        var ok = request.Cookies["oc_build"] is { } c && CryptographicOperations.FixedTimeEquals(Encoding.ASCII.GetBytes(c), Encoding.ASCII.GetBytes(key));
        if (!ok || (request.Path.StartsWithSegments("/api") && !request.Headers.ContainsKey("X-OpenCruise-Build"))) { context.Response.StatusCode = 403; return; }
        seen = DateTimeOffset.Now;
        try { await next(); }
        catch (Exception e) when (e is Problem or IOException or UnauthorizedAccessException or HttpRequestException)
        {
            context.Response.StatusCode = 400;
            await context.Response.WriteAsJsonAsync(new { error = e.Message });
        }
    });

    var page = new StreamReader(typeof(AppSettings).Assembly.GetManifestResourceStream("index.html")!).ReadToEnd();
    app.MapGet("/", (HttpContext context) =>
    {
        context.Response.Headers.ContentSecurityPolicy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
        return Results.Content(page, "text/html; charset=utf-8");
    });

    void Idle() { if (jobs.Running) throw new Problem("ほかの仕事が動いている間は、変えられません"); }
    var sessionPassword = "";      // 保存できない環境では、開いている間だけ覚えておく
    string Key() => settings.GetServerPassword() is { Length: > 0 } saved ? saved : sessionPassword;

    // ---------------------------------------------------------------- 状態
    app.MapGet("/api/state", (int? from) => new
    {
        ready = settings.Ready, job = jobs.Snapshot(from ?? 0),
        settings = new { settings.Distro, settings.Repo, settings.WorkDir, settings.SaveDir, settings.LicenseAccepted, settings.Pull, settings.Installer, settings.CarOs, settings.ServerUrl, hasPassword = Key() != "" },
    });
    app.MapGet("/api/items", () =>
    {
        var online = settings.SaveDir != "" && Directory.Exists(settings.SaveDir);
        long free = 0;
        try { if (settings.SaveDir != "") free = new DriveInfo(Path.GetFullPath(settings.SaveDir)).AvailableFreeSpace; } catch (IOException) { }
        return new { online, free, items = Library.List(settings.SaveDir).Select(i => new { i.Kind, i.Build, i.Size, i.Time, i.Notes, i.Base, name = Path.GetFileName(i.Path) }) };
    });

    // ---------------------------------------------------------------- はじめの設定
    app.MapGet("/api/setup/distros", async () => new { distros = await Wsl.DistrosAsync() });
    app.MapPost("/api/setup/find", async (JsonObject body) =>
    {
        var s = new AppSettings { Distro = (string)body["distro"]!, Repo = "", WorkDir = "" };
        var found = await Wsl.HelperAsync(s, new { @do = "find" });
        var repos = found["repos"]!.AsArray().Select(r => (string)r!).ToList();
        // この exe が入っているリポジトリ(Windows のフォルダ)も候補にする
        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d is not null; d = d.Parent)
            if (File.Exists(Path.Combine(d.FullName, "scripts", "build-os.sh")) && await Wsl.ToLinuxAsync(s.Distro, d.FullName) is { } path) { if (!repos.Contains(path)) repos.Add(path); break; }
        return new { repos, workdirs = found["workdirs"], drives = Window.Drives() };
    });
    app.MapPost("/api/setup/save", async (JsonObject body) =>
    {
        Idle();
        string Text(string name) => ((string?)body[name] ?? "").Trim();
        var save = Text("saveDir");
        if (OperatingSystem.IsWindows() && !(save.Length >= 3 && char.IsAsciiLetter(save[0]) && save[1] == ':' && save[2] == '\\')) throw new Problem(@"保存先は D:\OpenCruise のように、ドライブ文字から書いてください");
        if (!Directory.Exists(Path.GetPathRoot(Path.GetFullPath(save)))) throw new Problem("保存先のディスクがつながっていません");
        Directory.CreateDirectory(save);
        var next = new AppSettings { Distro = Text("distro"), Repo = Text("repo").TrimEnd('/'), WorkDir = Text("workDir").TrimEnd('/') };
        if (!next.WorkDir.StartsWith('/') || next.WorkDir.StartsWith("/mnt/", StringComparison.Ordinal)) throw new Problem("作業フォルダは、WSL の中(/home/… など)にしてください。Windows のディスク(/mnt/…)ではビルドできません");
        var info = await Wsl.HelperAsync(next, new { @do = "info" });
        if (!(bool)info["repoOk"]!) throw new Problem("そのフォルダは OpenCruise のリポジトリではありません(scripts/build-os.sh がありません)");
        (settings.Distro, settings.Repo, settings.WorkDir, settings.SaveDir) = (next.Distro, next.Repo, next.WorkDir, save);
        settings.LicenseAccepted = (bool?)body["license"] == true || (bool)info["licenseOk"]!;
        settings.Pull = (bool?)body["pull"] ?? settings.Pull;
        settings.Installer = (bool?)body["installer"] ?? settings.Installer;
        settings.Save();
        return info;
    });
    app.MapPost("/api/setup/info", async (JsonObject body) =>
        await Wsl.HelperAsync(new AppSettings { Distro = (string?)body["distro"] ?? settings.Distro, Repo = (string?)body["repo"] ?? settings.Repo, WorkDir = (string?)body["workDir"] ?? settings.WorkDir }, new { @do = "info" }));

    // ---------------------------------------------------------------- 判断
    app.MapPost("/api/judge", async (JsonObject body) =>
    {
        Idle();
        if (body["carOs"] is { } car) { settings.CarOs = (string)car!; settings.Save(); }
        return await Wsl.HelperAsync(settings, new { @do = "judge", @base = settings.CarOs, pull = settings.Pull && !settings.Repo.StartsWith("/mnt/", StringComparison.Ordinal) });
    });

    // ---------------------------------------------------------------- ビルドして保存
    app.MapPost("/api/build", (JsonObject body) =>
    {
        var kind = (string?)body["kind"] is "app" or "os" ? (string)body["kind"]! : throw new Problem("種類が正しくありません");
        if (!settings.Ready) throw new Problem("先に、はじめの設定をしてください");
        if (!Directory.Exists(settings.SaveDir)) throw new Problem("保存先のディスクがつながっていません: " + settings.SaveDir);
        var steps = new List<(string, string)> { ("check", "この PC の準備を確かめる"), ("judge", "ソースを確かめる") };
        if (kind == "os") steps.Add(("config", "部品の取得と設定"));
        steps.Add(("build", kind == "app" ? "アプリのビルド" : "OS のビルド"));
        steps.Add(("verify", kind == "app" ? "車の OS で動くか確かめる" : "OS の中身を記録する"));
        if (kind == "os" && settings.Installer) steps.Add(("installer", "インストーラーの作成"));
        steps.Add(("save", "保存先へ写す"));
        var names = steps.ToDictionary(s => s.Item1, s => s.Item2);
        jobs.Start("build", kind == "app" ? "アプリの更新を作る" : "OS の更新を作る", [.. steps], async () =>
        {
            var stop = jobs.Token;
            void OnEvent(JsonNode e)
            {
                var stage = (string)e["stage"]! is "check" ? "verify" : (string)e["stage"]!;
                jobs.Enter(stage, names.GetValueOrDefault(stage) ?? (string?)e["text"]);
                if (e["total"] is { } total) jobs.Progress((double)e["done"]!, (double)total!, (string?)e["now"] ?? "");
            }
            // 止めるとき: Linux の側に合図を送る(bitbake が片付けてから終わる)
            using var onStop = stop.Register(() => _ = Task.Run(async () =>
            {
                jobs.Log("止めています(動いている作業が片付くまで、1 分ほどかかることがあります)");
                try { await Wsl.HelperAsync(settings, new { @do = "cancel" }); } catch (Problem e) { jobs.Log(e.Message); }
            }));
            jobs.Enter("check", names["check"]);
            var info = await Wsl.HelperAsync(settings, new { @do = "info" });
            if (OperatingSystem.IsWindows() && (string?)info["user"] == "root")
                throw new Problem("この Linux は root で動く設定です。Yocto は root ではビルドできないので、ふつうのユーザーを作って既定にしてください(Ubuntu を一度開いて、ユーザー名とパスワードを決める)");
            if ((bool)info["running"]!) throw new Problem("WSL の中で、別のビルドが動いています。終わるのを待ってください");
            if (info["todo"]!.AsArray().Count > 0)
            {
                foreach (var t in info["todo"]!.AsArray()) jobs.Log("準備: " + (string)t!);
                await Wsl.HelperAsync(settings, new { @do = "prepare" }, _ => { }, jobs.Log, root: true);
            }
            stop.ThrowIfCancellationRequested();
            var result = (await Wsl.HelperAsync(settings, new { @do = "build", kind, @base = settings.CarOs, installer = settings.Installer }, OnEvent, jobs.Log)).AsObject();
            if ((bool?)result["needOs"] == true) return result;

            jobs.Enter("save", names["save"]);
            var files = result["files"]!.AsArray();
            var total = files.Sum(f => (long)f!["size"]!);
            long done = 0;
            if (new DriveInfo(Path.GetFullPath(settings.SaveDir)).AvailableFreeSpace < total + (200 << 20)) throw new Problem($"保存先の空きが足りません(要る {total / 1_000_000} MB)。できたものは WSL の中に残っています");
            foreach (var f in files)
            {
                var folder = (bool)f!["folder"]!;
                var saved = await Library.SaveAsync(settings.SaveDir, folder ? "installer" : kind, Wsl.ToWindows(settings.Distro, (string)f["path"]!), (string)result["build"]!,
                    (string?)result["notes"] ?? "", (string?)result["base"] ?? "", (string?)f["sha256"] ?? "", n => jobs.Progress(done += n, total, Path.GetFileName((string)f["path"]!)), stop);
                jobs.Log("保存しました: " + saved);
            }
            return result;
        });
        return Results.NoContent();
    });
    app.MapPost("/api/cancel", () => { jobs.Cancel(); return Results.NoContent(); });

    // ---------------------------------------------------------------- USB
    app.MapGet("/api/usb", async () => new
    {
        disks = (await Usb.ListAsync(settings.SaveDir)).Select(d => new
        {
            d.Number, d.Name, d.Id, d.Size, canFormat = d.Size <= Usb.MaxFormat,
            volumes = d.Volumes.Select(v => new { v.Letter, v.Fs, v.Label, v.Size, v.Free, old = Usb.OldUpdates(v).Count }),
        }),
    });
    app.MapPost("/api/usb", (JsonObject body) =>
    {
        var item = Library.Find(settings.SaveDir, (string)body["kind"]!, (string)body["build"]!);
        var id = (string)body["disk"]!;
        var letter = (string?)body["letter"] ?? "";
        var format = (bool?)body["format"] == true;
        if (format && item.Kind != "installer") throw new Problem("更新用の USB はフォーマットしません");
        (string, string)[] steps = format ? [("format", "フォーマットする"), ("copy", "書き込んで確かめる"), ("eject", "取り外せるようにする")] : [("copy", "書き込んで確かめる"), ("eject", "取り外せるようにする")];
        jobs.Start("usb", item.Kind == "installer" ? "新しい PC 用の USB を作る" : "更新用の USB を作る", steps, async () =>
        {
            var stop = jobs.Token;
            // 選んだあとに挿し替えられていないか、もう一度読んで確かめる
            var disk = (await Usb.ListAsync(settings.SaveDir)).Find(d => d.Id == id && d.Number == (int)body["number"]!) ?? throw new Problem("選んだ USB メモリが見つかりません。挿し直して、もう一度選んでください");
            UsbVolume volume;
            if (format) { jobs.Enter("format", "フォーマットする"); volume = await Usb.FormatAsync(jobs, disk, settings.SaveDir); }
            else volume = disk.Volumes.Find(v => v.Letter == letter) ?? throw new Problem("選んだ USB メモリが見つかりません。もう一度選んでください");
            jobs.Enter("copy", "書き込んで確かめる");
            if (item.Kind == "installer") await Usb.WriteInstallerAsync(jobs, item, volume, stop);
            else await Usb.WriteUpdateAsync(jobs, item, volume, stop);
            await MarkAsync(item, "usb");
            jobs.Enter("eject", "取り外せるようにする");
            var ejected = await Usb.EjectAsync(volume);
            return new JsonObject { ["usb"] = item.Kind, ["ejected"] = ejected, ["name"] = disk.Name };
        });
        return Results.NoContent();
    });

    // ---------------------------------------------------------------- 公開
    app.MapPost("/api/server", async (JsonObject body) =>
    {
        var url = Publisher.CleanUrl((string?)body["url"] ?? "");
        var password = (string?)body["password"] ?? "";
        if (password == "") password = Key();
        if (password == "") throw new Problem("更新サーバーの管理画面のパスワードを入れてください");
        await Publisher.CheckAsync(url, password);
        settings.ServerUrl = url;
        settings.SetServerPassword(password);
        settings.Save();
        sessionPassword = password;
        return Results.NoContent();
    });
    app.MapPost("/api/publish", (JsonObject body) =>
    {
        var item = Library.Find(settings.SaveDir, (string)body["kind"]!, (string)body["build"]!);
        if (item.Kind == "installer") throw new Problem("インストーラーは公開できません(USB で使います)");
        var password = Key();
        if (settings.ServerUrl == "" || password == "") throw new Problem("先に、更新サーバーをつないでください");
        jobs.Start("publish", "公開する", [("send", "更新サーバーへ送る"), ("publish", "公開する")], async () =>
        {
            var pem = settings.Distro == "" ? null : await Wsl.RunAsync(settings.Distro, "cat", settings.WorkDir + "/app-keys/app-update.pub.pem");
            await Publisher.SendAsync(jobs, item, settings.ServerUrl, password, pem ?? "", jobs.Token);
            await MarkAsync(item, "publish");
            return new JsonObject { ["published"] = item.Kind, ["build"] = item.Build };
        });
        return Results.NoContent();
    });

    // 「車に配った」印。次の判断で、この OS を基準にする
    async Task MarkAsync(Item item, string how)
    {
        if (item.Kind == "app") return;
        try
        {
            await Wsl.HelperAsync(settings, new { @do = "mark", kind = "os", build = item.Build, how = item.Kind == "installer" ? "installer" : how });
            settings.CarOs = "";
            settings.Save();
        }
        catch (Problem e) { jobs.Log("注意: 配った記録を残せませんでした: " + e.Message); }
    }

    app.MapPost("/api/open", (JsonObject body) =>
    {
        var path = body["build"] is { } b ? Library.Find(settings.SaveDir, (string)body["kind"]!, (string)b!).Path : settings.SaveDir;
        if (OperatingSystem.IsWindows()) Process.Start(new ProcessStartInfo("explorer.exe", body["build"] is null ? $"\"{path}\"" : $"/select,\"{path}\"") { UseShellExecute = false })?.Dispose();
        return Results.NoContent();
    });

    await app.StartAsync();
    var address = app.Urls.First().Replace("localhost", "127.0.0.1", StringComparison.Ordinal) + "/?k=" + key;
    await File.WriteAllTextAsync(addressFile, address);
    Window.Open(address);

    // 窓が閉じられて(画面からの問い合わせが止まって)、仕事も無ければ終わる。窓を小さくしている間は、問い合わせが 1 分に 1 回ほどに減る
    while (DateTimeOffset.Now - seen < TimeSpan.FromMinutes(3) || jobs.Running) await Task.Delay(2000);
    File.Delete(addressFile);
    await app.StopAsync();
}

internal static class Window
{
    public static void Open(string address)
    {
        if (!OperatingSystem.IsWindows()) { Console.WriteLine(address); return; }
        // Edge(無ければ Chrome)の「アプリの窓」で開く。タブもアドレス欄も無い、専用の窓になる
        foreach (var (root, tail) in new[]
        {
            (Environment.SpecialFolder.ProgramFilesX86, @"Microsoft\Edge\Application\msedge.exe"), (Environment.SpecialFolder.ProgramFiles, @"Microsoft\Edge\Application\msedge.exe"),
            (Environment.SpecialFolder.ProgramFiles, @"Google\Chrome\Application\chrome.exe"), (Environment.SpecialFolder.LocalApplicationData, @"Google\Chrome\Application\chrome.exe"),
        })
        {
            var exe = Path.Combine(Environment.GetFolderPath(root), tail);
            if (!File.Exists(exe)) continue;
            var info = new ProcessStartInfo(exe) { UseShellExecute = false };
            foreach (var a in (string[])["--app=" + address, "--window-size=1120,860", "--no-first-run", "--user-data-dir=" + Path.Combine(AppSettings.Folder, "window")]) info.ArgumentList.Add(a);
            try { Process.Start(info)?.Dispose(); return; } catch (System.ComponentModel.Win32Exception) { }
        }
        Process.Start(new ProcessStartInfo(address) { UseShellExecute = true })?.Dispose();
    }

    public static List<object> Drives() =>
        [.. DriveInfo.GetDrives().Where(d => d.DriveType is DriveType.Fixed or DriveType.Removable && d.IsReady && (OperatingSystem.IsWindows() || d.Name == "/"))
            .Select(d => (object)new { name = d.Name, label = d.VolumeLabel, free = d.AvailableFreeSpace, size = d.TotalSize, system = d.Name.StartsWith(Path.GetPathRoot(Environment.SystemDirectory) is { Length: > 0 } r ? r : "?", StringComparison.OrdinalIgnoreCase) })];

    public static void Message(string text) { if (OperatingSystem.IsWindows()) _ = MessageBoxW(0, text, "OpenCruise ビルド管理", 0x10); }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int MessageBoxW(nint owner, string text, string title, uint type);
}
