using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Server.Kestrel.Core.Features;

namespace OpenCruise.UpdateServer;

/// <summary>管理画面と、更新ファイルの送信(LAN 用の入口だけ)。</summary>
public static class AdminApi
{
    private sealed record PasswordBody(string Password, string? Current);
    private sealed record PublishBody(string Kind, string Build);
    private sealed record NotesBody(string Kind, string Build, string Notes);
    private sealed record CarBody(string Name);
    private sealed record CarChange(string? Name, bool? Enabled);
    private sealed record KeyBody(string Pem);

    private static readonly HashSet<string> Busy = [];

    public static void Map(WebApplication app)
    {
        var page = Encoding.UTF8.GetBytes(new StreamReader(typeof(AdminApi).Assembly.GetManifestResourceStream("admin.html")!).ReadToEnd());
        app.MapGet("/", () => Results.Redirect("/admin"));
        app.MapGet("/admin", (HttpContext context) =>
        {
            context.Response.Headers.ContentSecurityPolicy =
                "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
            return Results.Bytes(page, "text/html; charset=utf-8");
        });

        var api = app.MapGroup("/api").AddEndpointFilter(async (context, next) =>
        {
            try
            {
                // ほかのサイトのページから、ログイン中のブラウザーを使って操作されないように(この印は、ほかのサイトからは付けられない)
                var request = context.HttpContext.Request;
                if (!HttpMethods.IsGet(request.Method) && !request.Headers.ContainsKey("X-OpenCruise-Admin") && !request.Headers.ContainsKey("Authorization"))
                    return Results.StatusCode(StatusCodes.Status403Forbidden);
                return await next(context);
            }
            catch (PackageException e)
            {
                return Results.Json(new { error = e.Message }, statusCode: StatusCodes.Status400BadRequest);
            }
        });

        // ---- ログイン ----
        api.MapGet("/session", (HttpContext context, Access access) => new
        {
            signedIn = access.SignedIn(context),
            needPassword = !access.HasPassword,
            canSetup = !access.HasPassword && IsThisPc(context),
        });
        api.MapPost("/setup", (HttpContext context, PasswordBody body, Access access, Store store) =>
        {
            // 最初のパスワードは、このパソコンで開いたときだけ決められる(先に LAN のだれかに決められないように)
            if (access.HasPassword || !IsThisPc(context)) return Results.StatusCode(StatusCodes.Status403Forbidden);
            CheckPassword(body.Password);
            store.Change(d => d.AdminPassword = Access.HashPassword(body.Password));
            store.Note("管理画面のパスワードを決めました");
            access.SignIn(context);
            return Results.NoContent();
        });
        api.MapPost("/login", (HttpContext context, PasswordBody body, Access access, Store store) =>
        {
            var who = "admin:" + context.Connection.RemoteIpAddress;
            if (access.Blocked(who)) return Results.Json(new { error = "まちがいが続いたため、5 分ほど止めています" }, statusCode: 429);
            if (body.Password.Length > 200 || !access.PasswordOk(body.Password))
            {
                access.Failed(who);
                store.Note($"管理画面のログインに失敗しました({context.Connection.RemoteIpAddress})");
                return Results.Json(new { error = "パスワードが違います" }, statusCode: 401);
            }
            access.Succeeded(who);
            access.SignIn(context);
            return Results.NoContent();
        });
        api.MapPost("/logout", (HttpContext context, Access access) => { access.SignOut(context); return Results.NoContent(); });

        // ---- ここから先はログインが要る ----
        var admin = api.MapGroup("").AddEndpointFilter(async (context, next) =>
            context.HttpContext.RequestServices.GetRequiredService<Access>().SignedIn(context.HttpContext)
                ? await next(context) : Results.Json(new { error = "ログインしてください" }, statusCode: 401));

        admin.MapGet("/state", (Store store, Settings settings, InboxWatcher inbox) =>
        {
            var drive = new DriveInfo(Path.GetFullPath(store.Root));
            return store.Read(d => Results.Json(new
            {
                releases = d.Releases.OrderByDescending(r => r.Kind == "app").ThenByDescending(r => r.Build, StringComparer.Ordinal).Select(r => new
                {
                    r.Kind, r.Build, r.Version, r.File, r.Size, r.Sha256, r.Notes, r.Source, r.Signature, r.Via, r.Added,
                    published = r.Build == (r.Kind == "app" ? d.PublishedApp : d.PublishedOs),
                }),
                cars = d.Cars.Select(c => new { c.Id, c.Name, c.Enabled, c.Created, c.LastSeen }),
                log = d.Log.Take(100),
                problems = inbox.Problems().Select(p => new { file = p.File, reason = p.Reason }),
                hasUploadToken = d.UploadTokenHash != "",
                hasPublicKey = d.AppPublicKey != "",
                publicKeyId = KeyId(d.AppPublicKey),
                inbox = store.Inbox,
                free = drive.AvailableFreeSpace,
                lanUrls = LanUrls(settings.LanPort),
                publicUrl = settings.PublicUrl,
                tunnelPort = settings.TunnelPort,
            }, Settings.Json));
        });
        admin.MapPost("/publish", (PublishBody body, Store store) => { store.Publish(Kind(body.Kind), body.Build); return Results.NoContent(); });
        admin.MapPost("/notes", (NotesBody body, Store store) =>
        {
            if (body.Notes.Length > 4000) throw new PackageException("メモが長すぎます(4000 文字まで)");
            store.Change(d => (d.Releases.Find(r => r.Kind == body.Kind && r.Build == body.Build) ?? throw new PackageException("その版はありません")).Notes = body.Notes);
            return Results.NoContent();
        });
        admin.MapDelete("/releases/{kind}/{build}", (string kind, string build, Store store) => { store.Delete(Kind(kind), build); return Results.NoContent(); });

        admin.MapPost("/cars", (CarBody body, Store store) =>
        {
            var name = CarName(body.Name);
            var key = Access.NewKey(4);
            store.Change(d =>
            {
                if (d.Cars.Count >= 100) throw new PackageException("登録できる車は 100 台までです");
                d.Cars.Add(new Car { Id = Guid.NewGuid().ToString("N")[..8], Name = name, KeyHash = Access.HashKey(key), Created = DateTimeOffset.Now });
                return 0;
            });
            store.Note($"車「{name}」を登録しました");
            return Results.Json(new { key });
        });
        admin.MapPost("/cars/{id}", (string id, CarChange body, Store store) =>
        {
            var car = store.Read(d => d.Cars.Find(c => c.Id == id)) ?? throw new PackageException("その車はありません");
            var name = body.Name is null ? car.Name : CarName(body.Name);
            store.Change(_ => { car.Name = name; car.Enabled = body.Enabled ?? car.Enabled; return 0; });
            if (body.Enabled is { } on) store.Note($"車「{name}」の合言葉を{(on ? "使えるようにしました" : "止めました")}");
            return Results.NoContent();
        });
        admin.MapPost("/cars/{id}/key", (string id, Store store) =>
        {
            var car = store.Read(d => d.Cars.Find(c => c.Id == id)) ?? throw new PackageException("その車はありません");
            var key = Access.NewKey(4);
            store.Change(_ => car.KeyHash = Access.HashKey(key));
            store.Note($"車「{car.Name}」の合言葉を作り直しました");
            return Results.Json(new { key });
        });
        admin.MapDelete("/cars/{id}", (string id, Store store) =>
        {
            var name = store.Change(d =>
            {
                var car = d.Cars.Find(c => c.Id == id) ?? throw new PackageException("その車はありません");
                d.Cars.Remove(car);
                return car.Name;
            });
            store.Note($"車「{name}」の登録を消しました");
            return Results.NoContent();
        });

        admin.MapPost("/upload-token", (Store store) =>
        {
            var token = Access.NewKey(6);
            store.Change(d => d.UploadTokenHash = Access.HashKey(token));
            store.Note("送信用の合言葉を作り直しました");
            return Results.Json(new { token });
        });
        admin.MapPost("/public-key", async (KeyBody body, Store store, CancellationToken stop) =>
        {
            await store.SetPublicKeyAsync(body.Pem.Trim(), stop);
            return Results.NoContent();
        });
        admin.MapPost("/password", (HttpContext context, PasswordBody body, Access access, Store store) =>
        {
            if (!access.PasswordOk(body.Current ?? "")) throw new PackageException("今のパスワードが違います");
            CheckPassword(body.Password);
            store.Change(d => d.AdminPassword = Access.HashPassword(body.Password));
            access.SignOutAll();
            access.SignIn(context);
            store.Note("管理画面のパスワードを変えました");
            return Results.NoContent();
        });

        // ---- 送信(管理画面のドラッグと、scripts/publish-update.sh) ----
        // 大きなファイルが途中で切れても続きから送れるように、受け取った所までを GET で答え、PUT で続きを足していく。
        // 最後まで届いたら中身を確かめて一覧に入れる(公開は管理画面で行う)
        var upload = api.MapGroup("/upload").AddEndpointFilter(async (context, next) =>
        {
            var http = context.HttpContext;
            var access = http.RequestServices.GetRequiredService<Access>();
            if (access.SignedIn(http)) return await next(context);
            var who = "upload:" + http.Connection.RemoteIpAddress;
            if (access.Blocked(who)) return Results.Json(new { error = "合言葉のまちがいが続いたため、5 分ほど止めています" }, statusCode: 429);
            var header = http.Request.Headers.Authorization.ToString();
            if (header.StartsWith("Bearer ", StringComparison.Ordinal) && header.Length < 200 && access.UploadTokenOk(header[7..]))
            {
                access.Succeeded(who);
                return await next(context);
            }
            access.Failed(who);
            return Results.Json(new { error = "送信用の合言葉が違います(管理画面の「設定」で作れます)" }, statusCode: 401);
        });
        upload.MapGet("/{name}", (string name, long size, string? sha256, Store store, Settings settings) =>
        {
            CheckUpload(name, size, settings);
            var part = PartFile(store, name, size, sha256 ?? "");
            return Results.Json(new { offset = File.Exists(part) ? new FileInfo(part).Length : 0 });
        });
        upload.MapPut("/{name}", async (string name, long size, long offset, string? sha256, string? notes, HttpContext http, Store store, Settings settings, CancellationToken stop) =>
        {
            CheckUpload(name, size, settings);
            http.Features.Get<IHttpMaxRequestBodySizeFeature>()!.MaxRequestBodySize = size - offset;
            if (http.Features.Get<IHttpMinRequestBodyDataRateFeature>() is { } rate) rate.MinDataRate = null;   // 遅い Wi-Fi でも切らない
            var part = PartFile(store, name, size, sha256 ?? "");
            lock (Busy) if (!Busy.Add(part)) return Results.Json(new { error = "同じファイルを送っている途中です" }, statusCode: 409);
            try
            {
                var have = File.Exists(part) ? new FileInfo(part).Length : 0;
                if (offset != have) return Results.Json(new { error = "続きの場所が合いません", offset = have }, statusCode: 409);
                if (new DriveInfo(Path.GetFullPath(store.Root)).AvailableFreeSpace < size - have + (1L << 30))
                    throw new PackageException("サーバーのディスクの空きが足りません(1 GB は残します)");
                await using (var file = new FileStream(part, FileMode.Append, FileAccess.Write, FileShare.Read, 1 << 20, useAsync: true))
                {
                    try
                    {
                        await http.Request.Body.CopyToAsync(file, 1 << 20, stop);
                    }
                    catch (Exception e) when (e is IOException or OperationCanceledException or BadHttpRequestException)
                    {
                        // 途中で切れた。届いた所までは残し、次は続きから
                        await file.FlushAsync(CancellationToken.None);
                        return Results.Json(new { error = "途中で切れました", offset = file.Length }, statusCode: 400);
                    }
                }
                have = new FileInfo(part).Length;
                if (have < size) return Results.Json(new { offset = have, done = false });
                try
                {
                    var via = http.Request.Headers.ContainsKey("X-OpenCruise-Admin") ? "管理画面" : "送信";
                    var (release, already) = await store.ImportAsync(part, name, notes ?? "", sha256 ?? "", via, CancellationToken.None);
                    return Results.Json(new { offset = have, done = true, already, kind = release.Kind, build = release.Build, signature = release.Signature });
                }
                catch (PackageException)
                {
                    File.Delete(part);   // 壊れているので、次は初めから
                    throw;
                }
            }
            finally
            {
                lock (Busy) Busy.Remove(part);
            }
        });
        // ビルドする PC が、署名を確かめる鍵を最初の 1 回だけ渡す(登録済みなら変えない。変えるのは管理画面だけ)
        upload.MapPost("/public-key", async (KeyBody body, Store store, CancellationToken stop) =>
        {
            var current = store.Read(d => d.AppPublicKey);
            if (current == "") await store.SetPublicKeyAsync(body.Pem.Trim(), stop);
            else if (KeyId(current) != KeyId(body.Pem.Trim())) throw new PackageException("サーバーには別の署名の鍵が登録されています(変えるときは管理画面の「設定」で)");
            return Results.NoContent();
        });
    }

    private static bool IsThisPc(HttpContext context) => System.Net.IPAddress.IsLoopback(context.Connection.RemoteIpAddress!);

    private static string Kind(string kind) => kind is "app" or "os" ? kind : throw new PackageException("種類が正しくありません");

    private static string CarName(string name)
    {
        name = name.Trim();
        return name.Length is > 0 and <= 40 ? name : throw new PackageException("車の名前を 1〜40 文字で入れてください");
    }

    private static void CheckPassword(string password)
    {
        if (password.Length is < 8 or > 200) throw new PackageException("パスワードは 8 文字以上にしてください");
    }

    private static void CheckUpload(string name, long size, Settings settings)
    {
        if (name != Path.GetFileName(name) || !Packages.Acceptable(name))
            throw new PackageException("名前が更新ファイルの形ではありません(アプリは .ocapp、OS は opencruise-os-<ビルド番号>.raucb)");
        if (size <= 0 || size > settings.MaxFileGb * (1L << 30)) throw new PackageException($"大きさが正しくありません({settings.MaxFileGb} GB まで)");
    }

    private static string PartFile(Store store, string name, long size, string sha) =>
        Path.Combine(store.Partial, Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes($"{name}|{size}|{sha}")))[..24] + ".part");

    /// <summary>鍵の見分け(中身の sha256 の先頭)。scripts/publish-update.sh も同じものを出す。</summary>
    private static string KeyId(string pem)
    {
        if (pem == "") return "";
        var body = string.Concat(pem.Split('\n').Select(l => l.Trim()).Where(l => l != "" && !l.StartsWith("-----", StringComparison.Ordinal)));
        try { return Convert.ToHexStringLower(SHA256.HashData(Convert.FromBase64String(body)))[..12]; }
        catch (FormatException) { return "?"; }
    }

    private static IEnumerable<string> LanUrls(int port)
    {
        yield return $"http://{Environment.MachineName.ToLowerInvariant()}.local:{port}";
        foreach (var address in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces()
                     .Where(n => n.OperationalStatus == System.Net.NetworkInformation.OperationalStatus.Up
                                 && n.GetIPProperties().GatewayAddresses.Any(g => g.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork))
                     .SelectMany(n => n.GetIPProperties().UnicastAddresses)
                     .Where(a => a.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork && !System.Net.IPAddress.IsLoopback(a.Address) && Access.IsLan(a.Address)))
            yield return $"http://{address.Address}:{port}";
    }
}
